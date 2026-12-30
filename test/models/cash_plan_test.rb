require "test_helper"

class CashPlanTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 6, 30)

  setup do
    travel_to TODAY.noon
    @user = users(:empty)
    @family = @user.family
    @bank = account("Bank", Depository.new, 10_000)
    @card = account("Card", CreditCard.new, 400)
    @taxes = category("Taxes")
    @food = category("Food")
  end

  test "starts from the cash that no goal holds, less what the cards owe" do
    fund = account("Emergency fund", Depository.new, 3_000)
    save_for_goal(fund)

    assert_equal 13_000, plan.available_cash
    assert_equal 3_000, plan.earmarked_for_goals
    assert_equal 400, plan.card_debt
    assert_equal 9_600, plan.opening_cash
  end

  test "a payment covered by the rollover lowers the cash once and uses the rollover up" do
    set_budgets({ @taxes => { amount: 500, rollover: true, rolled_over: 700 } })
    planned "Tax", 1_200, Date.new(2026, 7, 5), category: @taxes

    june, july, august = plan.months.first(3)

    assert_equal 9_600, june.closing, "the unspent budget of June stays in the account"
    assert_equal 1_200, june.set_aside
    assert_equal 9_600 - 1_200, july.closing
    assert_equal 1_200, july.payments.sole.covered
    assert_equal 0, july.payments.sole.uncovered
    assert_equal 500, july.set_aside, "only July's own budget is left"
    assert_equal 500, august.spending, "without a further payment the budget counts as spending again"
  end

  test "reports the part of a payment that no budget covers" do
    set_budgets({ @taxes => { amount: 500, rollover: true, rolled_over: 700 } })
    planned "Tax", 2_000, Date.new(2026, 7, 5), category: @taxes

    payment = plan.months.second.payments.sole

    assert_equal 1_700, payment.covered
    assert_equal 300, payment.uncovered
  end

  test "a category saves its budget until its last planned payment" do
    set_budgets({ @taxes => { amount: 500, rollover: true, rolled_over: 700 } })
    planned "Tax", 1_200, Date.new(2026, 7, 5), category: @taxes
    planned "Tax", 2_000, Date.new(2026, 10, 15), category: @taxes

    months = plan.months

    assert_equal [ 0, 0, 0, 0 ], months[1..4].map(&:spending)
    assert_equal [ 500, 1_000, 1_500 ], months[1..3].map(&:set_aside)
    assert_equal 2_000, months[4].payments.sole.covered
    assert_equal 0, months[4].set_aside
    assert_equal 500, months[5].spending
  end

  test "what a saving category costs in a typical month still leaves the cash" do
    each_past_month { |date| spend(40, date, @taxes) }
    spend(6_000, Date.new(2026, 1, 20), @taxes)
    set_budgets({ @taxes => { amount: 500, rollover: true, rolled_over: 0 } })
    planned "Tax", 1_000, Date.new(2026, 9, 5), category: @taxes

    assert_equal 40, plan.months.second.spending
  end

  test "usual spending is the budget or the average month, whichever is higher" do
    each_past_month { |date| spend(300, date, @food) }
    each_past_month { |date| spend(100, date, @taxes) }
    set_budgets({ @food => { amount: 200 }, @taxes => { amount: 150 } })

    assert_equal 300 + 150, plan.months.second.spending
  end

  test "a payment without rollover uses the budget of its own month only" do
    set_budgets({ @food => { amount: 200 } })
    planned "Party", 500, Date.new(2026, 8, 10), category: @food

    june, july, august = plan.months.first(3)

    assert_equal 200, july.spending
    assert_equal 0, july.set_aside
    assert_equal 0, august.spending
    assert_equal 200, august.payments.sole.covered
    assert_equal 9_600 - june.spending - 200 - 500, august.closing
  end

  test "a subcategory's budget is not counted again in its parent" do
    rent = category("Rent", parent: @food)
    set_budgets({ @food => { amount: 900 }, rent => { amount: 700 } })

    assert_equal 900, plan.months.second.spending
  end

  test "money moved to savings lowers the cash but uses no budget" do
    set_budgets({ @taxes => { amount: 500, rollover: true, rolled_over: 700 } })
    planned "Retirement", 1_000, Date.new(2026, 7, 1), kind: "transfer"

    july = plan.months.second

    assert_equal 1_000, july.planned
    assert_nil july.payments.sole.covered
  end

  test "a payment from an account kept for a goal takes only the rest from the cash" do
    fund = account("Car fund", Depository.new, 3_000)
    save_for_goal(fund)
    planned "Car", 5_000, Date.new(2026, 9, 1), account: fund

    payment = plan.payments.sole

    assert_equal 3_000, payment.from_savings
    assert_equal 2_000, payment.from_cash
  end

  test "income is the expected income or the average month, whichever is lower" do
    each_past_month { |date| earn(2_000, date) }
    set_budgets({}, expected_income: 2_500)
    assert_equal 2_000, plan.months.second.income

    @family.budgets.update_all(expected_income: 1_500)
    assert_equal 1_500, plan.months.second.income
  end

  test "income can be a percentage of the budgeted income" do
    each_past_month { |date| earn(2_000, date) }
    set_budgets({}, expected_income: 2_500)
    CashPlan::Settings.for(@user, income_basis: "percentage", income_percentage: "80").save_for(@user)

    assert_equal 2_000, plan.months.second.income
    @family.budgets.find_by!(start_date: Date.new(2026, 8, 1)).update!(expected_income: 5_000)
    assert_equal 4_000, plan.months.third.income
  end

  test "a percentage uses the average month when no income is budgeted" do
    each_past_month { |date| earn(2_000, date) }
    CashPlan::Settings.for(@user, income_basis: "percentage", income_percentage: "50").save_for(@user)

    assert_equal 1_000, plan.months.second.income
  end

  test "income can be a fixed amount, zero included" do
    set_budgets({}, expected_income: 2_500)

    %w[3000 0].each do |amount|
      CashPlan::Settings.for(@user, income_basis: "fixed", income_amount: amount).save_for(@user)
      assert_equal amount.to_d, plan.last_month.income
    end
  end

  test "the current month counts only its remaining days" do
    travel_to Date.new(2026, 6, 16).noon
    set_budgets({ @food => { amount: 600 } }, expected_income: 1_000)
    spend(100, Date.new(2026, 6, 3), @food)

    june = plan(as_of: Date.new(2026, 6, 16)).months.first

    assert_equal 300, june.spending
    assert_equal 500, june.income
  end

  test "a past payment is listed and not counted" do
    past = planned("Old", 500, Date.new(2026, 6, 1))
    later = planned("Far", 500, Date.new(2028, 1, 1))

    assert_equal [ past ], plan.past_payments
    assert_equal [ later ], plan.later_payments
    assert_empty plan.payments
    assert_equal 9_600, plan.last_month.closing
  end

  test "warns when a month ends below the user's minimum" do
    planned "Car", 9_000, Date.new(2026, 8, 1)
    assert_not plan.below_minimum?

    assert CashPlan::Settings.for(@user, minimum: "1000").save_for(@user)
    assert plan.below_minimum?
    assert_equal Date.new(2026, 8, 1), plan.lowest_month.start_date
  end

  test "a bill without a budget or a history counts as usual spending" do
    @family.recurring_transactions.create!(
      name: "Insurance", amount: 90, currency: "USD", expected_day_of_month: 10, account: @bank,
      last_occurrence_date: TODAY, next_expected_date: Date.new(2026, 7, 10), manual: true, category: @food
    )

    assert_equal 90, plan.months.second.spending
  end

  test "a month without a budget takes the last one before it" do
    set_budgets({ @food => { amount: 200 } }, months: 2)

    assert_equal 200, plan.last_month.spending
  end

  private
    def plan(as_of: TODAY)
      CashPlan.for(@user, as_of: as_of)
    end

    def account(name, accountable, balance)
      @family.accounts.create!(name: name, accountable: accountable, balance: balance, currency: "USD", owner: @user)
    end

    def category(name, parent: nil)
      @family.categories.create!(name: name, color: "#111111", lucide_icon: "shapes", parent: parent)
    end

    def save_for_goal(account)
      @family.goals.create!(name: "Goal", target_amount: 9_000, currency: "USD") { |goal| goal.goal_accounts.build(account: account) }
    end

    def planned(name, amount, date, category: nil, account: nil, kind: "expense")
      @family.planned_payments.create!(name:, amount:, due_on: date, category:, account:, kind:, currency: "USD")
    end

    # The rollover into June comes from May's budget, as the app stores it.
    def set_budgets(lines, expected_income: nil, months: 7)
      earlier = lines.any? { |_, line| line[:rolled_over].to_i.positive? } ? -1 : 0

      (earlier...months).each do |ahead|
        budget = Budget.find_or_bootstrap(@family, start_date: Date.new(2026, 6, 1) + ahead.months, user: @user)
        total = lines.values.sum { |line| line[:amount] }
        budget.update!(budgeted_spending: total, expected_income: expected_income)
        lines.each do |category, line|
          amount = ahead.negative? ? line[:rolled_over].to_i : line[:amount]
          budget.budget_categories.find_by!(category: category).update!(budgeted_spending: amount, rollover_enabled: line[:rollover] || false)
        end
      end
      Rails.cache.clear
    end

    def each_past_month
      (1..12).each { |ago| yield Date.new(2026, 6, 15) - ago.months }
    end

    def spend(amount, date, category)
      entry(amount, date, category)
    end

    def earn(amount, date)
      entry(-amount, date, nil)
    end

    def entry(amount, date, category)
      @bank.entries.create!(name: "Entry", date: date, amount: amount, currency: "USD",
                            entryable: Transaction.new(category: category))
    end
end
