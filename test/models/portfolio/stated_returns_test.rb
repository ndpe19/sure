require "test_helper"

class Portfolio::StatedReturnsTest < ActiveSupport::TestCase
  setup do
    @family = Family.create!(name: "Stated", currency: "USD", locale: "en", date_format: "%m-%d-%Y")
    @first = Date.new(2026, 3, 1)
    @period = Period.custom(start_date: @first, end_date: @first + 4)
  end

  # The contribution posts on day 1, the balance takes it in on day 3, and the
  # excluded sweep of that cash and the derived balance of day 2 are noise.
  test "performance does not read a contribution and its later balance as returns" do
    account = restated_account

    performance = Portfolio::Performance.new(family: @family, account_ids: [ account.id ], period: @period)

    assert_in_delta 0.01, performance.time_weighted_return, 1e-9
    assert_operator performance.money_weighted_return, :<, 0.02
    assert_equal 0, performance.max_drawdown
    assert_in_delta 101, performance.index_series.last.last, 1e-6
    assert_equal 5_000, performance.drivers[:external_net]
    assert_equal 150, performance.drivers[:market]
    assert_equal 0, performance.drivers[:unexplained]
  end

  test "an account whose balances follow from its entries keeps its daily rows" do
    plain = plain_account

    assert_equal daily_rows([ plain.id ]), stated([ plain.id ]).rows
  end

  test "both kinds of account add up" do
    restated, plain = restated_account, plain_account
    rows = stated([ restated.id, plain.id ]).rows

    assert_equal 5, rows.size
    assert_equal 12_000, rows.first.value_open
    assert_equal 15_150 + 2_100, rows.last.value_close
    assert_equal 150 + 100, rows.sum(&:market)
    assert rows.all? { |row| row.unexplained.zero? }
  end

  test "a foreign account splits its change into market and currency" do
    account = restated_account(currency: "EUR")
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @first - 30, rate: 2)
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @first + 4, rate: 3)

    rows = stated([ account.id ]).rows

    assert_equal 20_000, rows.first.value_open
    assert_equal 45_450, rows.last.value_close
    assert_equal 10_000, rows.sum(&:external_flow)
    assert_equal 15_150, rows.sum(&:fx_effect)
    assert rows.all? { |row| row.unexplained.zero? }
    assert_not stated([ account.id ]).rate_missing?
  end

  test "a foreign account without a rate reports it" do
    assert stated([ restated_account(currency: "EUR").id ]).rate_missing?
  end

  # Only the daily reading values securities that came in without cash.
  test "an account that received securities keeps its daily rows" do
    account = restated_account
    account.entries.create!(name: "Journal", date: @first + 1, amount: 0, currency: "USD",
                            entryable: Trade.new(security: securities(:aapl), qty: 1, price: 0, currency: "USD", investment_activity_label: "Transfer"))

    assert_equal daily_rows([ account.id ]), stated([ account.id ]).rows
  end

  private
    def stated(ids)
      Portfolio::StatedReturns.new(account_ids: ids, currency: "USD", period: @period)
    end

    def daily_rows(ids)
      Portfolio::DailyReturns.new(account_ids: ids, currency: "USD", period: @period).rows
    end

    def restated_account(currency: "USD")
      account = create_account(currency)
      { -1 => 10_000, 0 => 10_000, 1 => 10_000, 2 => 16_000, 3 => 15_150, 4 => 15_150 }.each do |offset, value|
        account.balances.create!(date: @first + offset, balance: value, currency: currency, start_cash_balance: value)
        next if offset == 2

        account.entries.create!(name: "Balance", date: @first + offset, amount: value, currency: currency,
                                entryable: Valuation.new(kind: "reconciliation"))
      end
      contribution = Transaction.new(kind: "funds_movement", investment_activity_label: "Contribution")
      account.entries.create!(name: "Contribution", date: @first + 1, amount: -5_000, currency: currency, entryable: contribution)
      account.entries.create!(name: "Sweep", date: @first + 1, amount: 5_000, currency: currency, excluded: true,
                              entryable: Transaction.new(kind: "funds_movement"))
      account
    end

    def plain_account
      account = create_account("USD")
      account.balances.create!(date: @first - 1, balance: 2_000, currency: "USD", start_non_cash_balance: 2_000)
      account.balances.create!(date: @first + 2, balance: 2_100, currency: "USD", start_non_cash_balance: 2_000, net_market_flows: 100)
      account
    end

    def create_account(currency)
      @family.accounts.create!(name: "Account", balance: 0, currency: currency, accountable: Investment.new)
    end
end
