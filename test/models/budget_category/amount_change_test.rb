require "test_helper"

class BudgetCategory::AmountChangeTest < ActiveSupport::TestCase
  setup do
    @family = Family.create!(name: "Amounts", currency: "USD")
    @food = @family.categories.create!(name: "Food", color: "#4da568")
    @groceries = @family.categories.create!(name: "Groceries", parent: @food)
    @dining = @family.categories.create!(name: "Dining", parent: @food)

    @this_month = create_budget(0, { @food => 500, @groceries => 300, @dining => 200 })
    @next_month = create_budget(1, { @food => 600, @groceries => 400, @dining => 200 })
  end

  test "changes only its own month by default" do
    change(@groceries, 350)

    assert_equal [ 350, 550, 550 ], amounts(@this_month)
    assert_equal [ 400, 600, 600 ], amounts(@next_month)
  end

  test "changes every later month that has a budget" do
    in_two_months = create_budget(2, { @food => 500, @groceries => 300, @dining => 200 })
    without_budget = create_budget(3, total: nil)
    last_month = create_budget(-1, { @food => 500, @groceries => 300, @dining => 200 })

    change = change(@groceries, 350, future_months: true)

    assert_equal [ @next_month, in_two_months ], change.later_budgets
    [ @this_month, @next_month, in_two_months ].each { |budget| assert_equal [ 350, 550, 550 ], amounts(budget) }
    assert_equal [ 300, 500, 500 ], amounts(last_month)
    assert_empty without_budget.reload.budget_categories
    assert_nil without_budget.budgeted_spending
  end

  test "leaves the later months of another owner alone" do
    user = User.create!(family: @family, email: "amounts@example.com", password: "Passw0rd!")
    personal = create_budget(1, { @food => 500, @groceries => 300, @dining => 200 }, user: user)

    change(@groceries, 350, future_months: true)

    assert_equal [ 300, 500, 500 ], amounts(personal)
  end

  test "a fully allocated month's total follows a decrease" do
    change(@groceries, 100)

    assert_equal [ 100, 300, 300 ], amounts(@this_month)
  end

  test "unallocated money pays for an increase before the total grows" do
    @this_month.update!(budgeted_spending: 520)

    change(@groceries, 310)
    assert_equal [ 310, 510, 520 ], amounts(@this_month)

    change(@groceries, 350)
    assert_equal [ 350, 550, 550 ], amounts(@this_month)
  end

  test "a decrease with unallocated money keeps the total" do
    @this_month.update!(budgeted_spending: 520)

    change(@groceries, 100)

    assert_equal [ 100, 300, 520 ], amounts(@this_month)
  end

  test "an over-allocated month does not get worse or hide the problem" do
    @this_month.update!(budgeted_spending: 450)

    change(@groceries, 310)
    assert_equal [ 310, 510, 460 ], amounts(@this_month)

    change(@groceries, 300)
    assert_equal [ 300, 500, 460 ], amounts(@this_month)
  end

  test "a parent never holds less than its subcategories in a later month" do
    [ @groceries, @dining ].each { |category| line(@this_month, category).update!(budgeted_spending: 0) }

    change(@food, 450, future_months: true)

    assert_equal 450, line(@this_month, @food).budgeted_spending
    assert_equal 600, line(@next_month, @food).budgeted_spending
  end

  test "adds the missing line of a category created after a later month was opened" do
    fun = @family.categories.create!(name: "Fun", color: "#4da568")
    @this_month.budget_categories.create!(category: fun, budgeted_spending: 0, currency: "USD")

    change(fun, 80, future_months: true)

    assert_equal 80, line(@next_month, fun).budgeted_spending
    assert_equal 680, @next_month.reload.budgeted_spending
  end

  test "recomputes what the later months carry" do
    [ @this_month, @next_month ].each { |budget| line(budget, @groceries).update!(rollover_enabled: true) }

    change(@groceries, 350)

    assert_equal 350, line(@next_month, @groceries).rolled_over_amount
  end

  test "reads a blank amount as zero and refuses a negative one" do
    change(@groceries, nil)
    assert_equal 0, line(@this_month, @groceries).budgeted_spending

    change(@dining, "-5")
    assert_equal 0, line(@this_month, @dining).budgeted_spending
  end

  private
    def create_budget(months_from_now, amounts = {}, total: amounts[@food], user: nil)
      month = Date.current.beginning_of_month + months_from_now.months
      budget = @family.budgets.create!(start_date: month, end_date: month.end_of_month, currency: "USD", budgeted_spending: total, user: user)
      amounts.each { |category, amount| budget.budget_categories.create!(category: category, budgeted_spending: amount, currency: "USD") }
      budget
    end

    def change(category, amount, **options)
      BudgetCategory::AmountChange.new(line(@this_month, category), amount: amount, **options).tap(&:save!)
    end

    def line(budget, category)
      Budget.find(budget.id).budget_categories.find_by!(category: category)
    end

    # Groceries, its parent and the month's total.
    def amounts(budget)
      [ line(budget, @groceries).budgeted_spending, line(budget, @food).budgeted_spending, budget.reload.budgeted_spending ]
    end
end
