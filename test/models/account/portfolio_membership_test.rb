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

  test "return figures leave the cash account out, so adding it does not change them" do
    period = Period.last_30_days
    before = returns(period)

    @account.update!(show_in_portfolio: true)
    sync

    assert_equal before, returns(period)
    assert_equal 1, statement.return_unmeasured_count
    assert_nil statement(account_ids: [ @account.id ]).period_return_trend(period: period)
    assert_nil statement(account_ids: [ @account.id ]).performance(period: period).twr
  end

  test "a transfer in is a contribution to the portfolio, and a purchase or card bill is not a withdrawal" do
    @account.update!(show_in_portfolio: true)

    totals = statement(account_ids: [ @account.id ]).totals(period: Period.last_30_days)

    assert_equal 300, totals.contributions.amount
    assert_equal 0, totals.withdrawals.amount
  end

  test "an investment account taken out of the portfolio still keeps its holdings" do
    assert Account.new(accountable: Investment.new, show_in_portfolio: false).keeps_provider_holdings?
  end

  private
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
