require "test_helper"

class Portfolios::AccountSelectionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @cash = accounts(:depository)
    set_preview(true)
    sign_in @user
    ensure_tailwind_build
  end

  test "lists investment accounts switched on and cash accounts switched off" do
    get edit_portfolio_account_selection_path

    assert_response :success
    assert_select "input[type=checkbox][name='accounts[#{accounts(:investment).id}]'][checked]"
    assert_select "input[type=checkbox][name='accounts[#{@cash.id}]']:not([checked])"
    assert_select "input[name='accounts[#{accounts(:credit_card).id}]']", count: 0
  end

  test "a cash account the user adds shows on the portfolio page and stays a cash account" do
    get portfolio_path
    assert_select "#portfolio-accounts a[href='#{account_path(@cash, tab: "holdings")}']", count: 0

    patch portfolio_account_selection_path, params: { accounts: { @cash.id => "1" } }

    assert_redirected_to portfolio_path
    assert_equal "Depository", @cash.reload.accountable_type
    follow_redirect!
    assert_select "#portfolio-accounts a[href='#{account_path(@cash, tab: "holdings")}']"
    assert_match I18n.t("portfolios.kpi_row.unmeasured_accounts", count: 1), response.body
    assert_select "#portfolio-performance", text: /#{Regexp.escape(I18n.t("portfolios.performance.unmeasured_accounts"))}/
  end

  test "the page of a cash account alone renders without returns" do
    @cash.update!(show_in_portfolio: true)

    get portfolio_path(account_id: @cash.id)

    assert_response :success
    assert_select "#portfolio-accounts a", count: 1
  end

  test "with every account taken out the page still offers the choice" do
    @user.family.accounts.portfolio_eligible.each { |account| account.update!(show_in_portfolio: false) }

    get portfolio_path

    assert_response :success
    assert_select "a[href='#{edit_portfolio_account_selection_path}']"
  end

  test "a request without choices changes nothing" do
    patch portfolio_account_selection_path

    assert_redirected_to portfolio_path
    assert accounts(:investment).reload.in_portfolio?
  end

  test "is preview-gated like the page" do
    set_preview(false)

    patch portfolio_account_selection_path, params: { accounts: { @cash.id => "1" } }

    assert_redirected_to root_path
    assert_not @cash.reload.in_portfolio?
  end

  private
    def set_preview(enabled)
      @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => enabled))
    end
end
