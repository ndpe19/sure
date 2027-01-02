require "test_helper"

# A brokerage the user keeps as a cash account, linked through SimpleFIN and
# added to the portfolio.
class Account::PortfolioMembershipTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @family = @user.family
    Current.session = @user.sessions.create!
    Security::Resolver.any_instance.stubs(:resolve).raises("offline")

    @account = @family.accounts.create!(name: "Car fund", owner: @user, balance: 1000, cash_balance: 1000, currency: "USD", accountable: Depository.new(subtype: "savings"))
    item = SimplefinItem.create!(family: @family, name: "SF", access_url: "https://example.com/x")
    @linked = item.simplefin_accounts.create!(
      name: "Car fund", account_id: "sf_car", currency: "USD", account_type: "investment", current_balance: 1000,
      raw_holdings_payload: [
        { "id" => "h1", "symbol" => "VOO", "description" => "Vanguard S&P 500", "shares" => "2", "market_value" => "700", "currency" => "USD" },
        { "id" => "h2", "symbol" => "SPAXX", "description" => "Money market", "shares" => "250", "market_value" => "250", "currency" => "USD" }
      ]
    )
    AccountProvider.create!(account: @account, provider: @linked)
    @account.reload
    @account.set_current_balance(1000, schedule_sync: false)
    create_transaction(account: @account, date: 3.days.ago.to_date, amount: 200, name: "YOU BOUGHT VOO")
    create_transaction(account: @account, date: 2.days.ago.to_date, amount: -300, name: "Transfer in", kind: "funds_movement")
    create_transaction(account: @account, date: 1.day.ago.to_date, amount: 40, name: "Card bill", kind: "cc_payment")
  end

  test "a cash account outside the portfolio keeps no holdings" do
    sync

    assert_empty @account.holdings
  end

  test "a cash account in the portfolio keeps its holdings, and its balances do not change" do
    sync
    before = snapshot

    @account.update!(show_in_portfolio: true)
    2.times { sync }

    assert_equal %w[SPAXX VOO], @account.holdings.where(date: Date.current).map { |holding| holding.security.ticker }.sort
    assert_equal before, snapshot
  end

  test "the statement counts the holdings of a cash account once" do
    value_before = statement.portfolio_value
    @account.update!(show_in_portfolio: true)
    sync

    assert_equal value_before + 1000, statement.portfolio_value
    account_only = statement(account_ids: [ @account.id ])
    assert_equal 1000, account_only.allocation.sum { |row| row.amount.amount }
    assert_equal 50, account_only.cash_balance
    assert_equal 950, account_only.holdings_value
    InvestmentStatement::ALLOCATION_GROUPINGS.each do |grouping|
      assert_equal 1000, account_only.allocation_by(grouping).sum { |segment| segment.amount.amount }, grouping
    end
  end

  test "a cash account without holdings is in the value and in no other figure" do
    period = Period.last_30_days
    before = [ returns(period), statement.net_contributions(period: period), statement.totals(period: period).total_income ]

    @account.update!(show_in_portfolio: true)

    assert_equal before, [ returns(period), statement.net_contributions(period: period), statement.totals(period: period).total_income ]
    assert_equal 1, statement.return_unmeasured_count
    assert_nil statement(account_ids: [ @account.id ]).period_return_trend(period: period)
  end

  test "a brokerage kept as a cash account is measured from its stated balances and its real transfers" do
    brokerage = cash_brokerage(opening: 1000, stated: { 20 => 1010, 10 => 1330, 1 => 1295 })
    transfer_in(brokerage, 300, 12)
    create_transaction(account: brokerage, date: 11.days.ago.to_date, amount: 300, name: "Purchase into core", kind: "funds_movement")
    create_transaction(account: brokerage, date: 5.days.ago.to_date, amount: -90, name: "Sold", kind: "funds_movement")
    create_transaction(account: brokerage, date: 2.days.ago.to_date, amount: 50, name: "Sent", kind: "funds_movement").transaction.update!(investment_activity_label: "Withdrawal")
    create_transaction(account: brokerage, date: 2.days.ago.to_date, amount: -4, name: "Dividend").transaction.update!(investment_activity_label: "Dividend")
    period = Period.custom(start_date: 15.days.ago.to_date, end_date: Date.current)
    figures = statement(account_ids: [ brokerage.id ])

    assert_equal [ -50, 300 ], figures.contributions(period: period).map { |line| line.amount.amount }
    assert_equal 250, figures.net_contributions(period: period).amount
    assert_equal 35, figures.period_return_trend(period: period).value.amount
    assert_equal 4, figures.totals(period: period).total_income.amount
    assert_equal 0, figures.return_unmeasured_count
    assert figures.performance(period: period).twr.positive?
    assert figures.performance(period: period).mwr.positive?
  end

  test "money a cash brokerage held before its history starts is its starting balance" do
    brokerage = cash_brokerage(opening: 1000, stated: { 20 => 1010, 1 => 1330 })
    transfer_in(brokerage, 400, 25)
    transfer_in(brokerage, 300, 10)
    period = Period.custom(start_date: 2.years.ago.to_date, end_date: Date.current)
    figures = statement(account_ids: [ brokerage.id ])

    assert_equal [ [ 20.days.ago.to_date, 1010 ] ], figures.starting_balances(period: period).map { |start| [ start.date, start.amount.amount ] }
    assert_equal [ 300 ], figures.contributions(period: period).map { |line| line.amount.amount }
    assert_equal 1310, figures.net_contributions(period: period).amount
    assert_equal 20, figures.period_return_trend(period: period).value.amount
    assert_empty figures.starting_balances(period: Period.last_7_days)
  end

  test "a cash brokerage whose transfers explain its first balance has no starting balance" do
    brokerage = cash_brokerage(opening: 0, stated: { 20 => 401, 1 => 405 })
    transfer_in(brokerage, 400, 25)
    figures = statement(account_ids: [ brokerage.id ])
    period = Period.custom(start_date: 2.years.ago.to_date, end_date: Date.current)

    assert_empty figures.starting_balances(period: period)
    assert_equal 400, figures.net_contributions(period: period).amount
  end

  test "a transfer from a cash brokerage to an investment account in the portfolio is internal" do
    brokerage = cash_brokerage(opening: 1000, stated: { 20 => 1000, 1 => 700 })
    investment = accounts(:investment)
    out = create_transaction(account: brokerage, date: 10.days.ago.to_date, amount: 300, kind: "funds_movement")
    into = create_transaction(account: investment, date: 10.days.ago.to_date, amount: -300, kind: "funds_movement")
    Transfer.create!(inflow_transaction: into.transaction, outflow_transaction: out.transaction, status: "confirmed")
    period = Period.custom(start_date: 15.days.ago.to_date, end_date: Date.current)

    assert_equal 0, statement(account_ids: [ brokerage.id, investment.id ]).net_contributions(period: period).amount
    assert_equal 300, statement(account_ids: [ investment.id ]).net_contributions(period: period).amount
    assert_equal(-300, statement(account_ids: [ brokerage.id ]).net_contributions(period: period).amount)
  end

  test "an investment account taken out of the portfolio still keeps its holdings" do
    assert Account.new(accountable: Investment.new, show_in_portfolio: false).keeps_provider_holdings?
  end

  private
    # A cash account with a holding, whose balance somebody stated on some days
    # ({ days ago => balance }).
    def cash_brokerage(opening:, stated:)
      account = @family.accounts.create!(name: "Savings brokerage", owner: @user, balance: stated.values.last, currency: "USD",
                                         accountable: Depository.new, show_in_portfolio: true)
      account.entries.create!(name: "Opening", date: 30.days.ago.to_date, amount: opening, currency: "USD", entryable: Valuation.new(kind: "opening_anchor"))
      previous = opening
      30.downto(0) do |days_ago|
        date = days_ago.days.ago.to_date
        balance = stated.fetch(days_ago, previous)
        account.entries.create!(name: "Stated", date: date, amount: balance, currency: "USD", entryable: Valuation.new(kind: "reconciliation")) if stated.key?(days_ago)
        account.balances.create!(date: date, balance: balance, cash_balance: balance, start_cash_balance: previous, cash_adjustments: balance - previous, currency: "USD")
        previous = balance
      end
      account.holdings.create!(security: securities(:aapl), date: Date.current, qty: 1, price: previous, amount: previous, currency: "USD")
      account
    end

    def transfer_in(account, amount, days_ago)
      date = days_ago.days.ago.to_date
      bank = @bank ||= @family.accounts.create!(name: "Bank", owner: @user, balance: 0, currency: "USD", accountable: Depository.new)
      out = create_transaction(account: bank, date: date, amount: amount, kind: "funds_movement")
      into = create_transaction(account: account, date: date, amount: -amount, kind: "funds_movement")
      Transfer.create!(inflow_transaction: into.transaction, outflow_transaction: out.transaction, status: "confirmed")
    end

    def sync
      SimplefinAccount::Processor.new(SimplefinAccount.find(@linked.id)).process
      account = Account.find(@account.id)
      Balance::Materializer.new(account, strategy: :reverse).materialize_balances
      @account.reload
    end

    def statement(account_ids: nil)
      InvestmentStatement.new(Family.find(@family.id), user: @user, account_ids: account_ids)
    end

    def returns(period)
      performance = statement.performance(period: period)
      trend = statement.period_return_trend(period: period)
      [ performance.twr, performance.mwr, performance.index_series, trend&.current, trend&.previous ]
    end

    # Everything the choice must leave as it was.
    def snapshot
      family = Family.find(@family.id)
      income = IncomeStatement.new(family, user: @user)
      {
        account: @account.reload.attributes.slice("balance", "cash_balance", "accountable_type"),
        balances: @account.balances.order(:date).map { |b| [ b.date, b.end_balance, b.end_cash_balance, b.net_market_flows ] },
        kinds: @account.transactions.order(:id).pluck(:id, :kind),
        net_worth: BalanceSheet.new(family, user: @user).net_worth,
        spending: income.expense_totals(period: Period.last_30_days).total,
        income: income.income_totals(period: Period.last_30_days).total,
        available_cash: CashPlan.for(User.find(@user.id)).available_cash
      }
    end
end
