require "test_helper"

class BudgetCategory::SpendingHistoryTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    travel_to Date.new(2026, 8, 15)
    @family = Family.create!(name: "History", currency: "USD")
    @account = @family.accounts.create!(name: "Checking", accountable: Depository.new, currency: "USD", balance: 0, status: "active")
    @food = @family.categories.create!(name: "Food", color: "#4da568")
    @groceries = @family.categories.create!(name: "Groceries", parent: @food)
  end

  test "lists the six months before the budget, oldest first" do
    spend(@groceries, 999, on: Date.new(2026, 1, 31))
    spend(@groceries, 60, on: Date.new(2026, 2, 1))
    spend(@groceries, 40, on: Date.new(2026, 7, 31))
    spend(@groceries, 999, on: Date.new(2026, 8, 1))

    history = history_for(@groceries, month: Date.new(2026, 8, 1))

    assert_equal (2..7).map { |month| Date.new(2026, month, 1) }, history.months.map(&:start_date)
    assert_equal [ 60, 0, 0, 0, 0, 40 ], history.months.map(&:spending)
    assert_equal 40, history.last_month.spending
    assert_equal 60, history.highest
    assert_in_delta 100 / 6.0, history.average, 0.001
  end

  test "counts subcategories in the parent and takes refunds off" do
    spend(@food, 10, on: Date.new(2026, 7, 5))
    spend(@groceries, 50, on: Date.new(2026, 7, 6))
    spend(@groceries, -20, on: Date.new(2026, 7, 7))

    assert_equal 40, history_for(@food).last_month.spending
    assert_equal 30, history_for(@groceries).last_month.spending
  end

  test "looks back from the current month for a later budget" do
    spend(@groceries, 10, on: Date.new(2025, 1, 1))

    history = history_for(@groceries, month: Date.new(2026, 12, 1))

    assert_equal Date.new(2026, 7, 1), history.last_month.start_date
  end

  test "leaves out the months before the first transaction" do
    @account.entries.create!(name: "Opening balance", date: Date.new(2025, 1, 1), amount: 0, currency: "USD", entryable: Valuation.new(kind: "opening_anchor"))
    spend(@groceries, 30, on: Date.new(2026, 6, 20))

    history = history_for(@groceries)

    assert_equal [ 30, 0 ], history.months.map(&:spending)
    assert_equal 15, history.average
  end

  test "is empty for a family that starts this month" do
    assert_empty history_for(@groceries).months
  end

  test "follows a custom month start" do
    @family.update!(month_start_day: 15)
    spend(@groceries, 5, on: Date.new(2026, 7, 14))
    spend(@groceries, 7, on: Date.new(2026, 8, 14))

    history = history_for(@groceries, month: Date.new(2026, 8, 15))

    assert_equal [ [ Date.new(2026, 6, 15), 5 ], [ Date.new(2026, 7, 15), 7 ] ], history.months.map { |month| [ month.start_date, month.spending ] }
  end

  private
    def spend(category, amount, on:)
      create_transaction(account: @account, category: category, amount: amount, date: on)
    end

    def history_for(category, month: Date.new(2026, 8, 1))
      start_date, end_date = Budget.period_for(month, family: @family)
      budget = @family.budgets.create_with(currency: "USD", budgeted_spending: 100).find_or_create_by!(start_date: start_date, end_date: end_date)
      BudgetCategory::SpendingHistory.new(budget.budget_categories.create!(category: category, budgeted_spending: 100, currency: "USD"))
    end
end
