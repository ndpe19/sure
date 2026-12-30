require "test_helper"

class Portfolio::AccountSelectionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = users(:family_admin)
    @investment = accounts(:investment)
    @cash = accounts(:depository)
  end

  test "investment and crypto accounts are shown until the user takes them out" do
    assert @investment.in_portfolio?
    assert accounts(:crypto).in_portfolio?
    assert_not @cash.in_portfolio?
    assert_not accounts(:credit_card).in_portfolio?
    assert_equal selected_ids, Account.all.select(&:in_portfolio?).map(&:id).sort

    choose(@investment => false, @cash => true)

    assert_not @investment.reload.in_portfolio?
    assert @cash.reload.in_portfolio?
    assert_equal selected_ids, Account.all.select(&:in_portfolio?).map(&:id).sort
  end

  test "an account that cannot hold investments is never shown" do
    card = accounts(:credit_card)
    card.update!(show_in_portfolio: true)

    assert_not card.in_portfolio?
    assert_not_includes selected_ids, card.id
    assert_not_includes selection.accounts, card
  end

  test "a choice that matches the type is stored as no choice" do
    choose(@investment => false, @cash => true)
    choose(@investment => true, @cash => false)

    assert_nil @investment.reload.show_in_portfolio
    assert_nil @cash.reload.show_in_portfolio
  end

  test "an account the choices do not name keeps its choice" do
    @cash.update!(show_in_portfolio: true)

    choose(@investment => false)

    assert @cash.reload.in_portfolio?
  end

  test "a member cannot change an account they may only read" do
    member = users(:family_member)
    @cash.account_shares.where(user: member).destroy_all
    @cash.share_with!(member, permission: "read_only")
    member_selection = Portfolio::AccountSelection.new(user: member)

    assert_includes member_selection.accounts, @cash
    assert_not member_selection.editable?(@cash)
    member_selection.update!(@cash.id => true)

    assert_not @cash.reload.in_portfolio?
  end

  test "an account of another family is ignored" do
    other = families(:empty).accounts.create!(name: "Other", balance: 10, currency: "USD", accountable: Depository.new)

    selection.update!(other.id => true)

    assert_not other.reload.in_portfolio?
  end

  test "an added account gets the holdings its provider already sent" do
    item = SimplefinItem.create!(family: @user.family, name: "SF", access_url: "https://example.com/x")
    linked = item.simplefin_accounts.create!(name: "Savings", account_id: "sf_1", currency: "USD", account_type: "investment", current_balance: 5000)
    AccountProvider.create!(account: @cash, provider: linked)

    assert_enqueued_with(job: SimplefinHoldingsApplyJob, args: [ linked.id ]) { choose(@cash => true) }
    assert_no_enqueued_jobs(only: SimplefinHoldingsApplyJob) { choose(@cash => true) }
    assert_no_enqueued_jobs(only: SimplefinHoldingsApplyJob) { choose(@cash => false) }
  end

  private
    def selection = Portfolio::AccountSelection.new(user: @user)

    def choose(choices)
      selection.update!(choices.transform_keys(&:id))
    end

    def selected_ids = Account.in_portfolio.pluck(:id).sort
end
