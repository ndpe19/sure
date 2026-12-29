require "test_helper"

class Budget::RestOfYearTest < ActiveSupport::TestCase
  setup do
    travel_to Date.new(2026, 9, 15)
    @family = Family.create!(name: "Year", currency: "USD")
    @food = @family.categories.create!(name: "Food", color: "#4da568")
    @dining = @family.categories.create!(name: "Dining", parent: @food)
    @october = create_budget(10, { @food => 500, @dining => 200 }, income: 3000)
  end

  test "covers the later months of the calendar year" do
    assert_equal [ Date.new(2026, 11, 1), Date.new(2026, 12, 1) ], Budget::RestOfYear.new(@october).start_dates
    assert_empty Budget::RestOfYear.new(create_budget(12)).start_dates
  end

  test "stops at the last month that can have a budget" do
    march = Date.new(2028, 3, 1)
    budget = @family.budgets.create!(start_date: march, end_date: march.end_of_month, currency: "USD", budgeted_spending: 1)

    assert_equal Date.new(2028, 9, 1), Budget::RestOfYear.new(budget).start_dates.last
  end

  test "keeps the start day of families with their own month" do
    @family.update!(month_start_day: 25)
    budget = Budget.find_or_bootstrap(@family, start_date: Date.new(2026, 10, 25))
    budget.update!(budgeted_spending: 100)

    Budget::RestOfYear.new(budget).apply_plan!

    assert_equal [ 100, 100 ], [ Date.new(2026, 11, 25), Date.new(2026, 12, 25) ].map { |date| @family.budgets.find_by!(start_date: date).budgeted_spending }
  end

  test "the plan replaces every amount and gives a budget to months without one" do
    november = create_budget(11, { @food => 900, @dining => 0 }, income: 1)
    january = create_budget(1, { @food => 900, @dining => 0 }, year: 2027)
    line(@october, @dining).update!(rollover_enabled: true)

    changed = Budget::RestOfYear.new(@october).apply_plan!

    december = budget_in(12)
    assert_equal [ november, december ], changed
    assert_equal [ [ 500, 3000, 500, 200 ] ] * 2, [ november, december ].map { |budget| figures(budget) }
    assert line(december, @dining).rollover_enabled?
    assert_equal 200, line(november, @dining).rolled_over_amount
    assert_equal 900, line(january, @food).budgeted_spending
  end

  test "the totals leave the category amounts of a month that has a budget" do
    november = create_budget(11, { @food => 900, @dining => 100 }, income: 1)

    Budget::RestOfYear.new(@october).apply_totals!

    assert_equal [ 500, 3000, 900, 100 ], figures(november)
    assert_equal [ 500, 3000, 500, 200 ], figures(budget_in(12))
  end

  test "leaves the budgets of another owner alone" do
    user = User.create!(family: @family, email: "year@example.com", password: "Passw0rd!")
    personal = create_budget(11, { @food => 900, @dining => 100 }, user: user)

    Budget::RestOfYear.new(@october).apply_plan!

    assert_equal 900, line(personal, @food).budgeted_spending
    assert_equal 500, line(budget_in(11), @food).budgeted_spending
  end

  test "skips a month in another currency" do
    november = create_budget(11, { @food => 900, @dining => 100 })
    november.update!(currency: "EUR")

    changed = Budget::RestOfYear.new(@october).apply_plan!

    assert_equal [ budget_in(12) ], changed
    assert_equal 900, line(november, @food).budgeted_spending
  end

  private
    def create_budget(month, amounts = {}, income: nil, user: nil, year: 2026)
      date = Date.new(year, month, 1)
      budget = @family.budgets.create!(start_date: date, end_date: date.end_of_month, currency: "USD", budgeted_spending: amounts[@food] || 0, expected_income: income, user: user)
      amounts.each { |category, amount| budget.budget_categories.create!(category: category, budgeted_spending: amount, currency: "USD") }
      budget
    end

    def budget_in(month)
      @family.budgets.find_by(start_date: Date.new(2026, month, 1), user: nil)
    end

    def line(budget, category)
      Budget.find(budget.id).budget_categories.find_by!(category: category)
    end

    # Planned spending and income, then Food and Dining.
    def figures(budget)
      budget.reload
      [ budget.budgeted_spending, budget.expected_income, line(budget, @food).budgeted_spending, line(budget, @dining).budgeted_spending ]
    end
end
