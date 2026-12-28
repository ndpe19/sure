require "test_helper"

class Budget::CategoryOverviewTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = Family.create!(name: "Overview", currency: "USD")
    @account = @family.accounts.create!(name: "Checking", accountable: Depository.new, currency: "USD", balance: 0, status: "active")
    @budget = @family.budgets.create!(
      start_date: Date.current.beginning_of_month,
      end_date: Date.current.end_of_month,
      currency: "USD",
      budgeted_spending: 1000
    )
  end

  test "keeps an over-budget subcategory under its on-track parent" do
    parent = add_category("Food", budgeted: 300)
    dining = add_category("Dining", parent: parent, budgeted: 50)
    groceries = add_category("Groceries", parent: parent, budgeted: 250)
    spend(dining, 80)

    group = find_group(parent)

    assert_equal [ groceries, dining ], group.lines.map(&:category)
    refute group.line.any_over_budget?
    assert group.over_budget?
    assert_equal 1, group.over_budget_count
    assert overview.over_budget?
  end

  test "lists fixed groups first, the largest budget on top" do
    add_category("Utilities", budgeted: 100, fixed_expense: true)
    add_category("Fun", budgeted: 500)
    add_category("Housing", budgeted: 300, fixed_expense: true)

    fixed, flexible = overview.sections

    assert_equal :fixed, fixed.key
    assert_equal %w[Housing Utilities], fixed.groups.map { |group| group.category.name }
    assert_equal :flexible, flexible.key
    assert_equal "Fun", flexible.groups.first.category.name
  end

  test "lists flexible groups from the most to the least used, counting subcategories" do
    add_category("Alpha", budgeted: 500)
    busy = add_category("Busy", budgeted: 10)
    busy_child = add_category("Busy child", parent: busy, budgeted: 10)
    some = add_category("Some", budgeted: 100)
    2.times { spend(busy_child, 1, date: 3.months.ago.to_date) }
    spend(some, 1, date: 3.months.ago.to_date)
    3.times { spend(some, 1, date: 14.months.ago.to_date) }

    names = overview.sections.sole.groups.map { |group| group.category.name }

    assert_equal %w[Busy Some Alpha], names.first(3)
  end

  test "sets subcategories without budget and spending apart" do
    parent = add_category("Shopping", budgeted: 100)
    clothing = add_category("Clothing", parent: parent, budgeted: 100)
    unused = add_category("Hobbies", parent: parent)

    group = find_group(parent)

    assert_equal [ clothing ], group.lines.map(&:category)
    assert_equal [ unused ], group.unused_lines.map(&:category)
  end

  test "leaves out groups with no budget and no spending" do
    income = add_category("Income")
    add_category("Paychecks", parent: income)

    refute_includes overview.sections.flat_map(&:groups).map(&:category), income
    assert_includes overview.groups.map(&:category), income
  end

  test "a subcategory on its parent's budget has no remainder of its own" do
    parent = add_category("Utilities", budgeted: 200)
    water = add_category("Water", parent: parent)
    spend(water, 6)

    line = find_group(parent).lines.sole

    assert line.shared?
    assert_nil line.remaining
    assert_equal 0, line.percent_spent
    refute line.any_over_budget?
  end

  test "spending with no budget on either level reads as overspent" do
    parent = add_category("Travel")
    trip = add_category("Trip", parent: parent)
    spend(trip, 40)

    group = find_group(parent)

    refute group.lines.sole.shared?
    assert_equal(-40, group.lines.sole.remaining)
    assert_equal(-40, group.line.remaining)
    assert_equal 1, group.over_budget_count
  end

  test "a carry from the month before is shown on its own line and counts in the totals" do
    parent = add_category("Car", budgeted: 100)
    repair = add_category("Repair", parent: parent, budgeted: 100)
    @budget.budget_categories.find_by!(category: repair).update!(rollover_enabled: true, rolled_over_amount: 40)
    spend(repair, 30)

    group = find_group(parent)

    assert_equal 0, group.line.rolled_over
    assert_equal 40, group.lines.sole.rolled_over
    assert_equal 110, group.lines.sole.remaining
    assert_equal 110, group.line.remaining
  end

  test "uncategorized closes the flexible section and completes its totals" do
    add_category("Food", budgeted: 300)
    spend(nil, 25)

    section = overview.sections.sole

    assert section.groups.last.category.uncategorized?
    assert_equal 1000, section.budgeted
    assert_equal 25, section.actual_spending
    assert_equal 975, section.remaining
  end

  test "is over budget when only uncategorized spending exceeds its allocation" do
    add_category("Food", budgeted: 1000)
    spend(nil, 25)

    assert overview.over_budget?
  end

  test "a month without a budget is never over budget" do
    @budget.update!(budgeted_spending: nil)
    spend(add_category("Food"), 25)

    refute overview.over_budget?
  end

  private
    def overview
      Budget::CategoryOverview.new(Budget.find(@budget.id))
    end

    def find_group(category)
      overview.groups.find { |group| group.category == category }
    end

    def add_category(name, budgeted: 0, parent: nil, **attributes)
      @family.categories.create!(name: name, parent: parent, color: "#4da568", **attributes).tap do |category|
        @budget.budget_categories.create!(category: category, budgeted_spending: budgeted, currency: "USD")
      end
    end

    def spend(category, amount, date: @budget.start_date)
      create_transaction(account: @account, category: category, amount: amount, date: date)
    end
end
