require "test_helper"

class Goal::MonthlyTotalTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @user = @family.users.first
    @as_of = Date.new(2026, 12, 29)
    travel_to @as_of
    ExchangeRate.stubs(:provider).returns(nil)
  end

  test "adds up goals with a date and leaves out reserves, open-ended, paused and whole goals" do
    goal("Car", target: 6_000)
    goal("Trip", target: 3_000, saved: 600)
    goal("Someday", target: 5_000, date: nil)
    goal("Reached", target: 500, saved: 500)
    goal("Paused", target: 9_000).pause!
    goal("Reserve", target: 9_000, date: nil, kind: "maintained")

    assert_equal 2, total.goals_count
    assert_equal Money.new(840, "USD"), total.needed_money # 6,000 / 10 + 2,400 / 10
  end

  test "is the sum of the whole amounts printed for each goal" do
    3.times { |i| goal("Goal #{i}", target: 1_004) } # 100.40 each

    assert_equal Money.new(300, "USD"), total.needed_money
  end

  test "is empty when no goal has a monthly amount" do
    goal("Someday", target: 5_000, date: nil)

    assert_not total.any?
  end

  test "converts a goal in another currency, and leaves it out without a rate" do
    goal("Car", target: 6_000)
    goal("Paris", target: 1_000, currency: "EUR")

    assert_equal 1, total.goals_count
    assert_equal Money.new(600, "USD"), total.needed_money

    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @as_of, rate: 1.2)

    assert_equal 2, total.goals_count
    assert_equal Money.new(720, "USD"), total.needed_money
  end

  test "compares with average income minus average spending, without investment contributions" do
    goal("Car", target: 6_000)
    monthly_cash_flow(income: 5_000, spending: 3_000, invested: 1_200)

    assert @family.investment_contributions_as_spending?
    assert_equal Money.new(2_000, "USD"), total.average_left_money
    assert_equal Money.new(1_400, "USD"), total.difference_money
  end

  test "a payment made in only one of the months still lowers what is left" do
    goal("Car", target: 6_000)
    checking = monthly_cash_flow(income: 5_000, spending: 3_000)
    create_transaction(account: checking, date: Date.new(2026, 10, 15), amount: 3_000, name: "Tax")

    assert_equal Money.new(1_000, "USD"), total.average_left_money
  end

  test "averages the last 12 whole months, or as many as there are" do
    goal("Car", target: 6_000)
    checking = monthly_cash_flow(income: 5_000, spending: 3_000)
    create_transaction(account: checking, date: @as_of, amount: -9_000, name: "This month")
    assert_equal 3, total.months_averaged
    assert_equal Money.new(2_000, "USD"), total.average_left_money

    create_transaction(account: checking, date: Date.new(2025, 11, 30), amount: -9_000, name: "13 months ago")
    assert_equal 12, total.months_averaged
    assert_equal Money.new(500, "USD"), total.average_left_money # 6,000 / 12
  end

  test "has nothing to compare with before the first whole month" do
    goal("Car", target: 6_000)
    checking = @family.accounts.create!(name: "Checking", owner: @user, accountable: Depository.new, currency: "USD", balance: 0)
    create_transaction(account: checking, date: @as_of, amount: -5_000)

    assert_equal 0, total.months_averaged
    assert_nil total.average_left_money
  end

  test "the difference is negative when the goals need more than is left" do
    goal("House", target: 30_000)
    monthly_cash_flow(income: 5_000, spending: 3_000)

    assert_equal Money.new(-1_000, "USD"), total.difference_money
  end

  test "has nothing to compare with without income" do
    goal("Car", target: 6_000)
    monthly_cash_flow(spending: 3_000)

    assert_nil total.average_left_money
    assert_nil total.difference_money
  end

  private
    def total
      Goal::MonthlyTotal.new(Goal.active_prepared_for(@family), user: @user, as_of: @as_of)
    end

    # 300 days out, so the monthly amount is a tenth of what is missing.
    def goal(name, target:, saved: 0, date: @as_of + 300, currency: "USD", kind: "one_off")
      account = @family.accounts.create!(name: "#{name} pot", accountable: Depository.new, currency: currency, balance: saved)
      @family.goals.create!(name: name, target_amount: target, target_date: date, currency: currency, kind: kind) do |goal|
        goal.goal_accounts.build(account: account)
      end
    end

    def monthly_cash_flow(income: 0, spending: 0, invested: 0)
      checking = @family.accounts.create!(name: "Checking", owner: @user, accountable: Depository.new, currency: "USD", balance: 0)
      (1..3).each do |months|
        date = @as_of.beginning_of_month - months.months
        create_transaction(account: checking, date: date, amount: -income) if income.positive?
        create_transaction(account: checking, date: date, amount: spending) if spending.positive?
        create_transaction(account: checking, date: date, amount: invested, kind: "investment_contribution") if invested.positive?
      end
      checking
    end
end
