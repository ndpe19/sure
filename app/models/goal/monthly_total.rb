# One monthly amount for every goal with a target date, next to what its user has
# left to save in an average month.
#
# Whole currency units throughout, rounded goal by goal, so the total is the sum
# of the amounts printed for each goal and the difference is that of the two
# figures above it.
class Goal::MonthlyTotal
  MONTHS = 12

  def initialize(goals, user:, as_of:)
    @goals = goals
    @user = user
    @as_of = as_of
  end

  def any?
    needs.any?
  end

  def goals_count
    needs.size
  end

  def needed_money
    Money.new(needs.sum, currency)
  end

  # Income minus spending in an average month. An average and not a median: a
  # tax bill paid four times a year barely moves a median, yet it is money no
  # goal will get. Nil without tracked income, since spending alone does not say
  # what is left.
  def average_left_money
    return @average_left_money if defined?(@average_left_money)

    @average_left_money = if months_averaged.positive? && totals.income_money.positive?
      Money.new(((totals.income_money - totals.expense_money).amount / months_averaged).round, currency)
    end
  end

  # Whole months the average covers: the last 12, or fewer while the history is
  # shorter, so months before the first entry do not count as months without income.
  def months_averaged
    @months_averaged ||= begin
      first = [ period.start_date, family.earliest_activity_date&.beginning_of_month ].compact.max
      last = period.end_date
      [ (last.year * 12 + last.month) - (first.year * 12 + first.month) + 1, 0 ].max
    end
  end

  # Negative when the goals ask for more than is left.
  def difference_money
    average_left_money && average_left_money - needed_money
  end

  private
    # A goal whose currency has no rate yet drops out of the total and its
    # count; Goal#convert_money records it for the card's missing-rate warning.
    def needs
      @needs ||= @goals.filter_map do |goal|
        need = goal.monthly_need_money
        next if need.nil?

        amount = goal.convert_money(need, to: currency).amount.round
        amount if amount.positive?
      end
    end

    # The user's own accounts, as in their reports. Money moved into investment
    # accounts is left out of the spending, whatever the family's setting: it
    # feeds goals, so counting it would take it off twice.
    def totals
      @totals ||= IncomeStatement.new(family, user: @user).totals(
        transactions_scope: family.transactions.visible.excluding_pending.merge(Entry.excluding_scheduled)
                                  .in_period(period).where.not(kind: RetirementPlan::SAVING_KINDS),
        date_range: period.date_range
      )
    end

    def period
      @period ||= Period.custom(start_date: @as_of.beginning_of_month - MONTHS.months, end_date: @as_of.beginning_of_month - 1.day)
    end

    def family
      @user.family
    end

    def currency
      family.primary_currency_code
    end
end
