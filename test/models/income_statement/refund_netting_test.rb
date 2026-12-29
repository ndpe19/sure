require "test_helper"

class IncomeStatement::RefundNettingTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @income = @family.categories.create!(name: "Income")
    @rewards = @family.categories.create!(name: "Card rewards", parent: @income)
    @home = @family.categories.create!(name: "Home")
    @furniture = @family.categories.create!(name: "Furniture", parent: @home)
    @checking = @family.accounts.create!(name: "Checking", currency: @family.currency, balance: 0, accountable: Depository.new)
    @card = @family.accounts.create!(name: "Card", currency: @family.currency, balance: 0, accountable: CreditCard.new)

    @january = Date.new(2024, 1, 1)
    @february = Date.new(2024, 2, 1)
    create_transaction(account: @checking, amount: -3000, category: @income, date: @january)
    create_transaction(account: @card, amount: -40, category: @rewards, date: @january + 3.days)
    create_transaction(account: @card, amount: 1200, category: @furniture, date: @january + 4.days)
    create_transaction(account: @card, amount: 500, category: @home, date: @january + 4.days)
    create_transaction(account: @card, amount: -900, category: @furniture, date: @february + 9.days)
  end

  test "a refund lowers the spending of its category and rewards stay income" do
    totals = statement.net_totals_for(period(@january, @february.end_of_month))

    assert_equal 3040, totals[:income]
    assert_equal 800, totals[:expense]
  end

  test "a month with only a refund has less spending, not income, and months add up" do
    whole = period(@january, @february.end_of_month)
    months = statement.net_monthly_totals(period: whole)

    assert_equal({ income: 3040, expense: 1700 }, months.fetch(@january))
    assert_equal({ income: 0, expense: -900 }, months.fetch(@february))
    assert_equal statement.net_totals_for(whole)[:expense], months.values.sum { |month| month[:expense] }
  end

  test "daily spending subtracts a refund on the day it arrived" do
    whole = period(@january, @february.end_of_month)
    daily = statement.net_daily_expense_series(period: whole).to_h { |day| [ day.date, day.total ] }

    assert_equal({ @january + 4.days => 1700, @february + 9.days => -900 }, daily)

    filtered = statement.net_daily_expense_series(period: whole, category_ids: [ @furniture.id ])
    assert_equal [ 1200, -900 ], filtered.map(&:total)
  end

  test "money paid out of an income category lowers income" do
    create_transaction(account: @checking, amount: 100, category: @income, date: @january + 10.days)

    totals = statement.net_totals_for(period(@january, @january.end_of_month))
    assert_equal 2940, totals[:income]
    assert_equal 1700, totals[:expense]
  end

  test "uncategorized money keeps its direction" do
    create_transaction(account: @checking, amount: -70, date: @january + 10.days)
    create_transaction(account: @checking, amount: 30, date: @january + 11.days)

    totals = statement.net_totals_for(period(@january, @january.end_of_month))
    assert_equal 3110, totals[:income]
    assert_equal 1730, totals[:expense]
  end

  test "an account filter doesn't change which side a category is on" do
    create_transaction(account: @checking, amount: -25, category: @home, date: @january + 10.days)

    totals = statement.net_totals_for(period(@january, @january.end_of_month), account_ids: [ @checking.id ])
    assert_equal 3000, totals[:income]
    assert_equal(-25, totals[:expense])
  end

  private
    def statement
      IncomeStatement.new(@family)
    end

    def period(start_date, end_date)
      Period.custom(start_date: start_date, end_date: end_date)
    end
end
