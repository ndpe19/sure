require "test_helper"

class IncomeStatement::YearOverYearSpendingTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @account = @family.accounts.create!(name: "Checking", currency: @family.currency, balance: 0, accountable: Depository.new)
    @category = @family.categories.create!(name: "Shopping", color: "#000000")
  end

  test "runs this year to today and last year to its end" do
    spend 100, "2025-01-02"
    spend 200, "2025-06-30"
    spend 10, "2026-01-01"
    spend 5, "2026-06-15"
    spend 999, "2026-06-16"

    comparison = comparison_on("2026-06-15")

    assert_equal 166, comparison.current_series.size
    assert_equal 15, comparison.current_series.last.total
    assert_equal 365, comparison.previous_series.size
    assert_equal 300, comparison.previous_series.last.total
    assert_equal 100, comparison.previous_total_to_date
  end

  test "totals equal the net spending of Reports for the same dates" do
    spend 100, "2025-01-02"
    spend(-40, "2025-02-10")
    create_transaction(account: @account, amount: 12, date: Date.parse("2025-03-01"))
    create_transaction(account: @account, amount: 700, date: Date.parse("2025-03-02"), kind: "funds_movement")
    spend(1000, "2025-03-03").update!(excluded: true)
    spend 30, "2026-02-01"
    spend(-50, "2026-02-02")

    comparison = comparison_on("2026-02-10")
    comparison.periods.zip([ comparison.current_series, comparison.previous_series ]) do |period, series|
      assert_equal statement.net_totals_for(period)[:expense], series.last.total
    end
    assert_equal(-20, comparison.current_series.last.total)
    assert_equal 72, comparison.previous_series.last.total
  end

  test "lines the years up by calendar date around a leap day" do
    spend 7, "2027-02-28"
    spend 9, "2027-03-01"

    leap_day = comparison_on("2028-02-29")
    assert_equal Date.new(2027, 2, 28), leap_day.comparison_date
    assert_equal 7, leap_day.previous_total_to_date
    assert_equal 60, leap_day.current_series.last.position

    march = comparison_on("2028-03-01")
    assert_equal 16, march.previous_total_to_date
    assert_equal 61, march.current_series.last.position
    assert_equal [ 59, 61 ], march.previous_series.map(&:position)[58, 2]
    assert_equal 366, march.previous_series.last.position
  end

  test "counts a leap day of last year once March starts" do
    spend 4, "2028-02-29"

    assert_equal 0, comparison_on("2029-02-28").previous_total_to_date
    assert_equal 4, comparison_on("2029-03-01").previous_total_to_date
  end

  test "has one point on January 1 and zeros without spending" do
    comparison = comparison_on("2027-01-01")

    assert_equal [ 0 ], comparison.current_series.map(&:total)
    assert_equal 0, comparison.previous_total_to_date
  end

  test "narrows both years to the picked categories" do
    spend 10, "2026-01-01"
    spend 20, "2025-01-01"
    create_transaction(account: @account, amount: 500, date: Date.parse("2026-01-01"))

    comparison = comparison_on("2026-01-01")
    assert_equal 510, comparison.current_series.last.total
    assert_equal 10, comparison.current_series(category_ids: [ @category.id ]).last.total
    assert_equal 20, comparison.previous_total_to_date(category_ids: [ @category.id ])
  end

  private
    def spend(amount, date)
      create_transaction(account: @account, amount: amount, date: Date.parse(date), category: @category)
    end

    def statement
      IncomeStatement.new(@family, user: nil)
    end

    def comparison_on(date)
      travel_to Date.parse(date)
      IncomeStatement::YearOverYearSpending.new(statement)
    end
end
