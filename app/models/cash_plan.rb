# The cash a family will have at the end of each coming month: what is free
# today, plus the expected income, minus the usual spending and the planned
# payments.
#
# Cash moves only when money really leaves the account. Budget money that rolled
# over is permission to spend, not more cash: a payment it covers still lowers the
# cash, once, and uses up the rollover.
class CashPlan
  MONTHS = 12
  HISTORY_MONTHS = 12

  Month = Data.define(:start_date, :end_date, :income, :spending, :payments, :closing, :set_aside) do
    def planned
      payments.sum(0.to_d, &:from_cash)
    end
  end

  # `from_savings` is paid by an account whose money is already kept for a goal,
  # so it never was part of the cash. `covered` is the part of the rest that the
  # category's budget pays for; nil when no budget applies.
  Payment = Data.define(:planned_payment, :from_savings, :from_cash, :covered) do
    def uncovered
      covered && from_cash - covered
    end
  end

  attr_reader :budget, :user, :as_of

  # The plan on the budget that is the user's own: their personal one, or the
  # household's.
  def self.for(user, as_of: Date.current)
    new(Budget.find_or_bootstrap(user.family, start_date: as_of, user: user), user: user, as_of: as_of)
  end

  # `budget` is the current month's.
  def initialize(budget, user:, as_of: Date.current)
    @budget = budget
    @user = user
    @as_of = as_of
  end

  def currency
    budget.currency
  end

  def available_cash
    budget.available_cash
  end

  def earmarked_for_goals
    budget.earmarked_for_goals
  end

  # Card spending counts when it happens, so what the cards already owe is gone.
  def card_debt
    @card_debt ||= card_accounts.sum(0.to_d) { |account| convert(account.balance, account.currency) || 0 }
  end

  def opening_cash
    available_cash - earmarked_for_goals - card_debt
  end

  # The current month's remainder first, then MONTHS whole months.
  def months
    @months ||= begin
      cash = opening_cash

      periods.each_with_index.map do |(start_date, end_date), index|
        spending = category_lines.values.sum(0.to_d) { |line| line.start_month(index, share: share_left) }
        income = expected_income(index)
        payments = planned_in(start_date, end_date).map { |planned| pay(planned) }
        cash += income - spending - payments.sum(0.to_d, &:from_cash)

        Month.new(start_date:, end_date:, income:, spending:, payments:, closing: cash,
                  set_aside: category_lines.values.sum(0.to_d, &:set_aside))
      end
    end
  end

  def lowest_month
    months.min_by(&:closing)
  end

  def last_month
    months.last
  end

  def minimum
    settings.minimum.to_d
  end

  def settings
    @settings ||= CashPlan::Settings.for(user)
  end

  # What a whole month brings in, as of the next one.
  def monthly_income
    income_of(1)
  end

  def below_minimum?
    lowest_month.closing < minimum
  end

  def payments
    months.flat_map(&:payments)
  end

  # Dates that are over (the payment is in the accounts, or its date must
  # change) and dates after the last month. They are listed but not counted.
  def past_payments
    planned_payments.select { |planned| planned.due_on < as_of }
  end

  def later_payments
    planned_payments.select { |planned| planned.due_on > periods.last.last }
  end

  def any_payments?
    planned_payments.any?
  end

  def series
    points = [ { date: as_of, value: Money.new(opening_cash, currency) } ]
    points += months.map { |month| { date: month.end_date, value: Money.new(month.closing, currency) } }
    Series.from_raw_values(points.uniq { |point| point[:date] }, interval: "1 month")
  end

  # The categories behind the usual spending of the first whole month, largest
  # first.
  def spending_lines
    category_lines.values.select { |line| line.usual(1).round.positive? }.sort_by { |line| -line.usual(1) }
  end

  # Amounts left out because their currency has no exchange rate.
  def missing_currencies
    months
    (budget.missing_cash_currencies | @missing_currencies.to_a).to_a
  end

  private
    def family
      budget.family
    end

    def periods
      @periods ||= (0..MONTHS).map { |ahead| Budget.period_for(budget.start_date + ahead.months, family: family) }
    end

    def share_left
      @share_left ||= (budget.end_date - as_of + 1).to_d / (budget.end_date - budget.start_date + 1)
    end

    # ----- Income -----

    def income_of(index)
      settings.income(budgeted: month_budgets[index]&.expected_income.to_d, average: average_income)
    end

    def expected_income(index)
      monthly = income_of(index)
      return monthly unless index.zero?

      by_share = [ [ monthly - budget.actual_income, 0 ].max, monthly * share_left ].min
      [ by_share, scheduled_income ].max
    end

    def average_income
      @average_income ||= begin
        totals = history_periods.map { |period| income_statement.income_totals(period: period).total.to_d }
        totals.any? ? totals.sum / totals.size : 0.to_d
      end
    end

    # Declared income still to arrive this month: a salary on the last day is not
    # spread over the month like the rest.
    def scheduled_income
      occurrences = family.recurring_occurrences.open_status
                          .joins(:recurring_transaction)
                          .merge(RecurringTransaction.active.typed_income.accessible_by(user))
                          .where(recurring_transactions: { account_id: budget.cash_accounts.select(:id) })
                          .where(due_on: as_of..budget.end_date)
                          .includes(:recurring_transaction).to_a
      RecurringOccurrence.preload_confirmed_allocated(occurrences)
      occurrences.sum(0.to_d) { |occurrence| convert(occurrence.remaining_amount, occurrence.currency) || 0 }
    end

    # ----- Usual spending -----

    def category_lines
      @category_lines ||= (own_budget_categories + [ budget.uncategorized_budget_category ]).to_h do |budget_category|
        id = budget_category.category_id
        [ id, build_line(budget_category, children_with_own_budget(id)) ]
      end
    end

    def build_line(budget_category, children)
      id = budget_category.category_id
      own = ->(&amount) { [ amount.call(budget_category) - children.sum(0.to_d, &amount), 0 ].max }

      CashPlan::CategoryLine.new(
        category: budget_category.category,
        budgets: month_budgets.map { |month| own_allocation(month, id, children) },
        rollovers: month_budgets.map { |month| month_line(month, id)&.rollover_enabled? || false },
        history: history_periods.map { |period| own.call { |line| budget.budget_category_spending_in(period, line).to_d } },
        bills_monthly: bills_monthly.fetch(id, 0.to_d),
        carried: id ? budget_category.rolled_over_amount.to_d : 0.to_d,
        spent: own.call { |line| line.actual_spending.to_d },
        payment_months: payment_months.fetch(id, [])
      )
    end

    # Categories that hold money of their own: every parent, and the
    # subcategories that got a budget in any month of the plan. The other
    # subcategories share their parent's.
    def own_budget_categories
      @own_budget_categories ||= budget.budget_categories.select(&:category_id).select do |line|
        !line.subcategory? || month_budgets.any? { |month| month_line(month, line.category_id)&.[](:budgeted_spending).to_d.positive? }
      end
    end

    def children_with_own_budget(category_id)
      return [] if category_id.nil?

      own_budget_categories.select { |line| line.category.parent_id == category_id }
    end

    def own_allocation(month, category_id, children)
      return 0.to_d if category_id.nil?

      allocation = month_line(month, category_id)&.[](:budgeted_spending).to_d
      [ allocation - children.sum(0.to_d) { |child| month_line(month, child.category_id)&.[](:budgeted_spending).to_d }, 0 ].max
    end

    def line_for(category)
      return category_lines[nil] if category.nil?

      category_lines[category.id] || category_lines[category.parent_id] || category_lines[nil]
    end

    # The budget that applies in each month of the plan. A month without one
    # takes the last one before it.
    def month_budgets
      @month_budgets ||= begin
        later = budget.later_budgets.includes(budget_categories: :category).index_by(&:start_date)
        latest = budget.initialized? ? budget : budget.most_recent_initialized_budget
        periods.map { |start_date, _| latest = later[start_date] || latest }
      end
    end

    def month_line(month, category_id)
      return nil if month.nil?

      @month_lines ||= {}
      (@month_lines[month.id] ||= month.budget_categories.index_by(&:category_id))[category_id]
    end

    # Whole months before the current one, without those before the first entry.
    def history_periods
      @history_periods ||= begin
        first_activity = family.earliest_activity_date
        HISTORY_MONTHS.downto(1).filter_map do |ago|
          start_date, end_date = Budget.period_for(budget.start_date - ago.months, family: family)
          Period.custom(start_date:, end_date:) if first_activity && end_date >= first_activity
        end
      end
    end

    def income_statement
      @income_statement ||= family.income_statement(user: user, accounts: budget_accounts)
    end

    def budget_accounts
      family.accounts.where(owner_id: budget.user_id).included_in_reports if budget.user_id
    end

    # What each category's bills cost in an average month of the plan.
    def bills_monthly
      @bills_monthly ||= family.recurring_transactions.bills.accessible_by(user)
                               .includes(:category, :recurrence_rules)
                               .each_with_object(Hash.new(0.to_d)) do |bill, totals|
        amount = convert(bill.amount.abs, bill.currency)
        next if amount.nil?

        dates = bill.schedule.occurrences_between(periods[1].first, periods.last.last)
        totals[own_category_id(bill.category)] += amount * dates.size / MONTHS
      end
    end

    # ----- Planned payments -----

    def planned_payments
      @planned_payments ||= family.planned_payments.accessible_by(user).chronological
                                  .includes(:account, category: :parent).to_a
    end

    def planned_in(start_date, end_date)
      planned_payments.select { |planned| planned.due_on.between?([ start_date, as_of ].max, end_date) }
    end

    def payment_months
      @payment_months ||= periods.each_with_index.with_object({}) do |((start_date, end_date), index), months|
        planned_in(start_date, end_date).select(&:expense?).each do |planned|
          (months[own_category_id(planned.category)] ||= []) << index
        end
      end
    end

    def own_category_id(category)
      return nil if category.nil?

      ids = own_budget_categories.map(&:category_id)
      [ category.id, category.parent_id ].compact.find { |id| ids.include?(id) }
    end

    def pay(planned)
      amount = convert(planned.amount, planned.currency) || 0.to_d
      from_savings = take_from_savings(planned.account, amount)
      from_cash = amount - from_savings
      covered = line_for(planned.category).cover(from_cash) if planned.expense?

      Payment.new(planned_payment: planned, from_savings:, from_cash:, covered:)
    end

    def take_from_savings(account, amount)
      return 0.to_d if account.nil? || !account.accountable_type.in?(%w[Depository])

      @savings_left ||= {}
      @savings_left[account.id] ||= savings_in(account)
      taken = [ amount, @savings_left[account.id] ].min
      @savings_left[account.id] -= taken
      taken
    end

    # What goals hold of this account. Only that part is outside the cash.
    def savings_in(account)
      return 0.to_d unless budget.cash_accounts.exists?(id: account.id)

      [ goals.sum(0.to_d) { |goal| goal.backing_within([ account.id ], currency: currency).to_d }, 0 ].max
    end

    def goals
      @goals ||= Goal.prepared_for(family, scope: family.goals.where.not(state: Goal::RELEASED_STATES))
    end

    # The same owner's cards as Budget#cash_accounts has bank accounts.
    def card_accounts
      scope = family.accounts.visible.included_in_reports.where(accountable_type: "CreditCard")
      budget.user_id ? scope.where(owner_id: budget.user_id) : scope.accessible_by(user)
    end

    def convert(amount, from_currency)
      Money.new(amount, from_currency).exchange_to(currency).amount.to_d
    rescue Money::ConversionError
      (@missing_currencies ||= Set.new) << from_currency
      nil
    end
end
