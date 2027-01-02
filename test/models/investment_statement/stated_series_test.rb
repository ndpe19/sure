require "test_helper"

class InvestmentStatement::StatedSeriesTest < ActiveSupport::TestCase
  setup do
    @family = Family.create!(name: "Stated", currency: "USD", locale: "en", date_format: "%m-%d-%Y")
    @account = @family.accounts.create!(name: "401K", balance: 0, currency: "USD", accountable: Investment.new)
    @first = Date.new(2026, 3, 1)
  end

  test "a contribution counts on the day its balance rises, and derived days keep the last stated value" do
    state(-1 => 10_000, 0 => 10_000, 4 => 15_100, 5 => 15_200)
    derive(1 => 9_000, 2 => 16_000, 3 => 14_000)
    contribute(5_000, day: 1)

    days = series(0..5).days

    assert_equal [ 10_000, 10_000, 10_000, 10_000, 15_100, 15_200 ], days.map(&:close)
    assert_equal [ 0, 0, 0, 0, 5_000, 0 ], days.map(&:flow)
    assert_equal [ 0, 0, 0, 0, 100, 100 ], days.map(&:gain)
  end

  test "a contribution dated before the range but settled inside it is not a gain" do
    state(-3 => 10_000, 1 => 15_000)
    derive(-1 => 12_345, 0 => 11_111)
    contribute(5_000, day: -1)

    days = series(0..2).days

    assert_equal 10_000, days.first.open
    assert_equal [ 0, 5_000, 0 ], days.map(&:flow)
    assert_equal 0, days.sum(&:gain)
  end

  test "a contribution at the end of the range whose balance rises after it is not a loss" do
    state(-1 => 10_000, 2 => 10_000, 3 => 15_000)
    contribute(5_000, day: 2)

    days = series(0..2).days

    assert_equal 0, days.sum(&:flow)
    assert_equal 0, days.sum(&:gain)
  end

  test "a contribution that no balance shows yet waits" do
    travel_to Date.new(2026, 3, 4).noon
    state(-1 => 10_000, 2 => 10_010, 3 => 10_020)
    contribute(5_000, day: 2)

    days = series(0..3).days

    assert_equal 0, days.sum(&:flow)
    assert_equal 20, days.sum(&:gain)
  end

  test "a contribution entered a few days late counts on the day the balance rose" do
    state(-1 => 10_000, 0 => 10_000, 1 => 15_000, 2 => 15_000, 3 => 15_000)
    contribute(5_000, day: 3)

    assert_equal [ 0, 5_000, 0, 0 ], series(0..3).days.map(&:flow)
  end

  test "a withdrawal is matched as a contribution is" do
    state(-1 => 10_000, 0 => 10_050, 1 => 10_060, 2 => 7_060)
    contribute(-3_000, day: 0)

    days = series(0..2).days

    assert_equal [ 0, 0, -3_000 ], days.map(&:flow)
    assert_equal [ 50, 10, 0 ], days.map(&:gain)
  end

  test "a contribution with no stated balance soon after it counts at the next one" do
    state(-1 => 10_000, 25 => 15_500)
    contribute(5_000, day: 2)

    assert_equal [ [ @first + 25, 5_000, 500 ] ], series(0..25).days.reject { |day| day.flow.zero? }.map { |day| [ day.date, day.flow, day.gain ] }
  end

  test "an account that begins in the range arrives with its first balance" do
    state(2 => 7_000, 3 => 7_070)
    contribute(7_000, day: 2)

    days = series(0..3).days

    assert_equal [ 0, 0, 7_000, 0 ], days.map(&:arrived)
    assert_equal [ 0, 0, 0, 0 ], days.map(&:flow)
    assert_equal 70, days.sum(&:gain)
  end

  test "a range without a stated day of its own stays at the last stated value" do
    state(-1 => 10_000)
    derive(0 => 9_000, 1 => 9_500)

    assert_equal [ 10_000, 10_000 ], series(0..1).days.map(&:close)
  end

  test "balances worked out before the first stated day do not open the range" do
    derive(-1 => 100, 0 => 100)
    state(1 => 10_000, 2 => 10_050)

    days = series(0..2).days

    assert_equal [ 0, 10_000, 0 ], days.map(&:arrived)
    assert_equal 50, days.sum(&:gain)
  end

  test "an account nobody stated a balance for is measured from its own balances" do
    derive(-1 => 1_000, 2 => 1_500, 3 => 1_520)
    contribute(500, day: 2)

    assert_equal [ 0, 0, 0, 20 ], series(0..3).days.map(&:gain)
  end

  test "an account leaves with its value after its cut-off" do
    state(-1 => 10_000, 1 => 10_100, 2 => 0)

    days = series(0..3, active_until: @first + 1).days

    assert_equal [ 10_000, 10_100, 0, 0 ], days.map(&:close)
    assert_equal [ 0, 0, -10_100, 0 ], days.map(&:arrived)
    assert_equal 100, days.sum(&:gain)
  end

  test "an account without balances has no days" do
    assert_empty series(0..3).days
  end

  private
    def series(offsets, active_until: nil)
      InvestmentStatement::StatedSeries.new(@account, date_range: (@first + offsets.begin)..(@first + offsets.end), active_until: active_until)
    end

    def state(values)
      values.each do |offset, value|
        @account.entries.create!(name: "Balance", date: @first + offset, amount: value, currency: "USD",
                                 entryable: Valuation.new(kind: "reconciliation"))
      end
      derive(values)
    end

    def derive(values)
      values.each do |offset, value|
        @account.balances.create!(date: @first + offset, balance: value, currency: "USD", start_cash_balance: value)
      end
    end

    def contribute(amount, day:)
      @account.entries.create!(name: "Contribution", date: @first + day, amount: -amount, currency: "USD",
                               entryable: Transaction.new(kind: "funds_movement", investment_activity_label: "Contribution"))
    end
end
