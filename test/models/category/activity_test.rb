require "test_helper"

class Category::ActivityTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    travel_to Date.new(2026, 12, 15)
    @family = families(:dylan_family)
    @user = users(:family_admin)
    @parent = @family.categories.create!(name: "Food activity", color: "#4da568")
    @child = @family.categories.create!(name: "Dining activity", color: "#4da568", parent: @parent)
  end

  test "each interval totals its own bars" do
    spend 10, on: "2025-12-31"
    spend 20, on: "2026-01-01"
    spend 30, on: "2026-10-05"
    spend 40, on: "2026-12-14"
    spend 50, on: "2026-12-15"

    assert_equal 50, activity("daily").total
    assert_equal 90, activity("weekly").total
    assert_equal 90, activity("monthly").total
    assert_equal 120, activity("quarterly").total
    assert_equal 140, activity("yearly").total
    assert_equal 10, activity("yearly", date: Date.new(2025, 6, 1)).total
  end

  test "the list of a bar adds up to the bar for every interval" do
    spend 10, on: "2026-12-01"
    spend 25, on: "2026-12-14", category: @child
    spend(-5, on: "2026-12-15")

    Category::Activity::INTERVALS.each do |interval|
      activity = activity(interval)
      bar = activity.bars.find(&:selected)

      assert_equal activity.total, bar.total, interval
      assert_equal activity.transactions.sum { |transaction| transaction.entry.amount }, bar.total, interval
      assert_equal activity.transactions.count, activity.transactions_count, interval
    end
  end

  test "agrees with the budget and leaves out what it does not count" do
    spend 100, on: "2026-12-02"
    spend 40, on: "2026-12-03", category: @child
    spend(-15, on: "2026-12-04")
    spend 500, on: "2026-12-05", kind: "funds_movement"
    spend 600, on: "2026-12-05", excluded: true
    spend 700, on: "2026-12-20"
    spend(800, on: "2026-12-06").transaction.update!(extra: { plaid: { pending: true } })
    budget = Budget.find_or_bootstrap(@family, start_date: Date.new(2026, 12, 1), user: @user)

    assert_equal 125, activity.total
    assert_equal 125, budget.budget_categories.find_by!(category: @parent).actual_spending
    assert_equal 40, activity(category: @child).total
    assert_equal [ 3, 100, 125.to_d / 3 ], [ activity.transactions_count, activity.largest_transaction, activity.average_transaction ]
  end

  test "an income category counts money in as positive" do
    salary = @family.categories.create!(name: "Salary activity", color: "#4da568")
    spend(-3000, on: "2026-12-01", category: salary)
    spend 200, on: "2026-12-02", category: salary

    assert activity(category: salary).income?
    assert_equal 2800, activity(category: salary).total
  end

  test "uncategorized holds only transactions without a category" do
    before = activity(category: Category.uncategorized).total
    spend 30, on: "2026-12-10"
    spend 12, on: "2026-12-10", category: nil

    assert_equal before + 12, activity(category: Category.uncategorized).total
  end

  test "converts foreign amounts and skips those without a rate" do
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: Date.new(2026, 12, 10), rate: 1.5)
    spend 10, on: "2026-12-10", currency: "EUR"
    spend 10, on: "2026-12-10", currency: "XAF"

    assert_equal 15, activity.total
    assert_equal 2, activity.transactions_count
    assert_equal 15, activity.average_transaction
  end

  test "monthly bars follow the family's budget months" do
    @family.update!(month_start_day: 10)
    spend 10, on: "2026-12-09"
    spend 20, on: "2026-12-10"

    assert_equal Date.new(2026, 12, 10)..Date.new(2027, 1, 9), activity.selected_period.date_range
    assert_equal 20, activity.total
  end

  test "the chart ends today and its arrows page through the history" do
    spend 10, on: "2020-01-10"
    latest = activity

    assert_equal 30, latest.bars.size
    assert_equal Date.new(2026, 12, 1), latest.bars.last.period.start_date
    assert_nil latest.later_last_date

    earlier = activity(last_date: latest.earlier_last_date)
    assert_equal Date.new(2025, 9, 1), earlier.bars.last.period.start_date
    assert_equal Date.new(2026, 12, 1), earlier.later_last_date
    assert_equal Date.new(2026, 12, 1), earlier.selected_period.start_date

    oldest = activity(date: Date.new(2020, 1, 1))
    assert oldest.bars.any?(&:selected)
    assert_equal Date.new(2020, 1, 1), oldest.bars.first.period.start_date
    assert_nil oldest.earlier_last_date
  end

  test "a selection in the future stays on the chart" do
    future = activity(date: Date.new(2027, 2, 1))

    assert future.bars.last.selected
    assert_equal Date.new(2027, 2, 1), future.anchor_date
  end

  test "a changed interval keeps the latest day of the selection that is not in the future" do
    assert_equal Date.new(2026, 12, 15), activity.anchor_date
    assert_equal Date.new(2026, 11, 30), activity(date: Date.new(2026, 11, 3)).anchor_date
  end

  test "the average leaves out the current bar and the time before the category was used" do
    spend 1, on: "2026-10-01"
    spend 9, on: "2026-10-02"
    spend 30, on: "2026-11-02"
    spend 500, on: "2026-12-02"

    assert_equal 20, activity.average
    assert_equal 3, activity.bars.size
  end

  test "an unknown interval falls back to months" do
    assert_equal "monthly", activity("hourly").interval
  end

  test "finds the interval that has a bar for the dates" do
    {
      [ "2026-12-01", "2026-12-31" ] => "monthly",
      [ "2026-10-01", "2026-12-31" ] => "quarterly",
      [ "2026-01-01", "2026-12-31" ] => "yearly",
      [ "2026-07-01", "2026-12-31" ] => nil
    }.each do |(start_date, end_date), interval|
      found = Category::Activity.interval_for(Date.parse(start_date), Date.parse(end_date), family: @family)
      interval ? assert_equal(interval, found) : assert_nil(found)
    end
  end

  test "the axis has round steps and room for negative bars" do
    assert_equal [ 0, 250, 500, 750, 1000 ], Category::Activity::Axis.new([ 860, 90 ]).ticks
    axis = Category::Activity::Axis.new([ 30, -10 ])
    assert_equal [ -10, 0, 10, 20, 30 ], axis.ticks
    assert_equal 25, axis.position(0)
    assert_operator Category::Activity::Axis.new([ 0 ]).ticks.size, :>, 1
  end

  private
    def activity(interval = "monthly", category: @parent, **options)
      Category::Activity.new(category, family: @family, income_statement: @family.income_statement(user: @user), interval: interval, **options)
    end

    def spend(amount, on:, category: @parent, **attributes)
      create_transaction(amount: amount, date: Date.parse(on), category: category, **attributes)
    end
end
