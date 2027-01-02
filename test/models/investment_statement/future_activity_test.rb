require "test_helper"

# Two linked accounts as SimpleFIN reports them from day to day: holdings at
# each sync, and every cash move as a Transaction. Checks that each figure the
# portfolio shows around a return keeps telling the market from the money.
class InvestmentStatement::FutureActivityTest < ActiveSupport::TestCase
  START = Date.new(2027, 1, 4)

  setup do
    @family = families(:empty)
    @item = @family.simplefin_items.create!(name: "Example Brokerage", access_url: "https://example.com/access")
    @fund = Security.create!(ticker: "XIDX", exchange_operating_mic: "XNAS")
    @core = Security.create!(ticker: "XCORE", exchange_operating_mic: "XNAS")
    @account = @family.accounts.create!(name: "IRA", balance: 0, currency: "USD", accountable: Investment.new(subtype: "roth_ira"))
    sfin = @item.simplefin_accounts.create!(name: "IRA", account_id: "ira", currency: "USD", account_type: "investment", current_balance: 0)
    @provider = AccountProvider.create!(account: @account, provider: sfin)
    @account.entries.create!(name: "Start", date: START - 20, amount: 10_000, currency: "USD", entryable: Valuation.new(kind: "opening_anchor"))

    sync 0, fund: 8_000, core: 2_000
    buy 0, 100
  end

  test "only the market moves the return" do
    sync 1, fund: 8_080, core: 2_000
    sync 2, fund: 7_676, core: 2_000

    assert_figures 0..2, gain: -324, twr: 9_676 / 10_000.0 - 1, drawdown: 1 - 9_676 / 10_080.0
  end

  test "a contribution that shows at once, and the purchase it pays for, are no return" do
    sync 1, fund: 8_000, core: 9_500
    contribute 1, 7_500
    assert_figures 0..1, gain: 0, twr: 0
    assert_equal 0, day_change.value.amount

    sync 2, fund: 15_000, core: 2_500
    buy 2, 7_000
    sync 3, fund: 15_150, core: 2_500

    assert_figures 0..3, gain: 150, twr: 150 / 17_500.0
    assert_equal 7_500, statement.net_contributions(period: period(0..3)).amount
  end

  test "a contribution that shows some days after it posts is no return on any day" do
    sync 1, fund: 8_000, core: 2_000
    contribute 1, 7_500
    assert_figures 0..1, gain: 0, twr: 0

    sync 2, fund: 8_100, core: 2_000
    assert_figures 0..2, gain: 100, twr: 0.01

    sync 3, fund: 8_100, core: 9_500
    assert_figures 0..3, gain: 100, twr: 0.01
    assert_equal 0, day_change.value.amount
  end

  test "a contribution on a day the market falls leaves the fall" do
    sync 1, fund: 7_600, core: 4_000
    contribute 1, 2_000

    assert_figures 0..1, gain: -400, twr: 11_600 / 12_000.0 - 1, drawdown: 1 - 11_600 / 12_000.0
    assert_equal(-400, day_change.value.amount)
  end

  test "a withdrawal is no loss" do
    sync 1, fund: 8_000, core: 500
    contribute 1, -1_500

    assert_figures 0..1, gain: 0, twr: 0
  end

  test "a dividend is a return, whether it stays in cash or is reinvested" do
    sync 1, fund: 8_000, core: 2_040
    transact 1, -40, label: "Dividend", kind: "standard"
    sync 2, fund: 8_060, core: 2_040
    transact 2, -60, label: "Dividend", kind: "standard"
    transact 2, 60, label: "Reinvestment", excluded: true

    assert_figures 0..2, gain: 100, twr: 0.01
    drivers = performance(0..2).drivers
    assert_equal [ 100, 0, 0, 0 ], drivers.values_at(:income, :market, :external_net, :unexplained)
  end

  test "missed syncs leave a gap and no false return" do
    sync 1, fund: 8_000, core: 2_000
    contribute 3, 7_500
    sync 15, fund: 8_100, core: 9_500

    assert_figures 0..15, gain: 100, twr: 100 / 17_500.0
  end

  # Nothing in the period itself says that this account has no Trades, and the
  # sweep into the core fund has no label.
  test "a period that only holds a contribution and its sweep is no return" do
    sync 30, fund: 8_000, core: 2_000
    sync 31, fund: 8_000, core: 9_500
    contribute 31, 7_500
    transact 31, 7_500, label: nil, excluded: true

    assert_figures 30..31, gain: 0, twr: 0
  end

  private
    def sync(offset, fund:, core:)
      date = START + offset
      travel_to date.noon
      { @fund => fund, @core => core }.each do |security, amount|
        @account.holdings.create!(security: security, date: date, qty: amount, price: 1, amount: amount, currency: "USD", account_provider: @provider)
      end
      @account.set_current_balance(fund + core, schedule_sync: false)
      rebuild
    end

    def rebuild
      Balance::Materializer.new(@account.reload, strategy: :reverse).materialize_balances
    end

    def contribute(offset, amount)
      transact offset, -amount, label: amount.positive? ? "Contribution" : "Withdrawal"
    end

    def buy(offset, amount)
      transact offset, amount, label: "Buy", excluded: true
    end

    def transact(offset, amount, label:, kind: "funds_movement", excluded: false)
      @account.entries.create!(name: label || "Sweep", date: START + offset, amount: amount, currency: "USD", excluded: excluded,
                               entryable: Transaction.new(kind: kind, investment_activity_label: label))
      rebuild
    end

    def assert_figures(offsets, gain:, twr:, drawdown: 0)
      figures = performance(offsets)

      assert_in_delta gain, statement.period_return_trend(period: period(offsets)).value.amount, 0.01, "period return"
      assert_in_delta twr, figures.time_weighted_return, 1e-6, "time-weighted"
      assert_in_delta drawdown, figures.max_drawdown, 1e-6, "drawdown"
      assert_in_delta 100 * (1 + twr), figures.index_series.last.last, 1e-4, "return index"
      assert_equal gain.positive?, figures.money_weighted_return.to_d.round(9).positive?, "money-weighted" if figures.money_weighted_return
    end

    def performance(offsets)
      statement.performance(period: period(offsets))
    end

    def day_change
      statement.day_change
    end

    def statement
      InvestmentStatement.new(@family.reload)
    end

    def period(offsets)
      Period.custom(start_date: START + offsets.begin, end_date: START + offsets.end)
    end
end
