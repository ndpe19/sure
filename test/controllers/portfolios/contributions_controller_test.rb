require "test_helper"

class Portfolios::ContributionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @account = accounts(:investment)
    set_preview(true)
    sign_in @user
    ensure_tailwind_build
  end

  test "the overview links its figure to the list for the same period and account" do
    contribute(@account, 300)

    get portfolio_path(period: "last_7_days", account_id: @account.id)

    path = portfolio_contributions_path(start_date: 7.days.ago.to_date, end_date: Date.current, account_id: @account.id)
    assert_select "a[data-turbo-frame=drawer][href='#{path}']", text: "$300.00"
  end

  test "lists the contributions of the period with their total" do
    paid_in = contribute(@account, 300)
    other = contribute(accounts(:crypto), 40)
    earlier = contribute(@account, 999, date: 40.days.ago.to_date)

    get portfolio_contributions_path(start_date: 7.days.ago.to_date, end_date: Date.current)

    assert_response :success
    assert_select "#contributions-total", text: "$340.00"
    assert_select "#contributions-list li", count: 2
    assert_select "#contributions-list a[href='#{entry_path(paid_in)}']", text: /\$300\.00/
    assert_select "#contributions-list a[href='#{entry_path(other)}']", text: /\$40\.00/
    assert_select "a[href='#{entry_path(earlier)}']", count: 0
  end

  test "the account filter narrows the list" do
    contribute(@account, 300)
    contribute(accounts(:crypto), 40)

    get portfolio_contributions_path(start_date: 7.days.ago.to_date, end_date: Date.current, account_id: @account.id)

    assert_select "#contributions-total", text: "$300.00"
    assert_select "#contributions-list li", count: 1
  end

  test "a starting balance has its own line and is in the total" do
    start = InvestmentStatement::StartingBalance.new(account: @account, date: 3.days.ago.to_date, amount: Money.new(1_000, "USD"))
    InvestmentStatement.any_instance.stubs(:starting_balances).returns([ start ])
    contribute(@account, 300)

    get portfolio_contributions_path(start_date: 7.days.ago.to_date, end_date: Date.current)

    assert_select "#contributions-total", text: "$1,300.00"
    assert_select "dt", text: /#{I18n.t("portfolios.contributions.show.starting_balance")}/
  end

  test "another family's contributions never show" do
    stranger = families(:empty).accounts.create!(name: "Not yours", balance: 1, currency: "USD", accountable: Investment.new)
    contribute(stranger, 500)

    get portfolio_contributions_path(start_date: 7.days.ago.to_date, end_date: Date.current, account_id: stranger.id)

    assert_select "#contributions-list", count: 0
    assert_no_match "$500.00", response.body
  end

  test "says so when the period has none" do
    get portfolio_contributions_path(start_date: 7.days.ago.to_date, end_date: Date.current)

    assert_select "p", text: I18n.t("portfolios.contributions.show.empty")
  end

  test "is closed without preview features" do
    set_preview(false)

    get portfolio_contributions_path

    assert_redirected_to root_path
  end

  private
    def set_preview(enabled)
      @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => enabled))
    end

    def contribute(account, amount, date: 2.days.ago.to_date)
      account.entries.create!(
        name: "Contribution #{amount}", date: date, amount: -amount, currency: account.currency,
        entryable: Transaction.new(investment_activity_label: "Contribution")
      )
    end
end
