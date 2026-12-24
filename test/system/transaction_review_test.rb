require "application_system_test_case"

class TransactionReviewTest < ApplicationSystemTestCase
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
    Entry.delete_all
    @user.family.update!(transaction_review: true)

    account = accounts(:depository)
    @first = create_transaction(account: account, name: "First to review", amount: 10)
    @second = create_transaction(account: account, name: "Second to review", amount: 20)
    @reviewed = create_transaction(account: account, name: "Reviewed before", amount: 30)
    Transaction.where(id: [ @first, @second ].map(&:entryable_id)).update_all(needs_review: true)
  end

  test "marking a row as reviewed takes it out of the inbox" do
    visit transactions_url(q: { review_status: [ "needs_review" ] })

    assert_selector "##{dom_id(@first)}"
    assert_selector "##{dom_id(@second)}"
    assert_no_selector "##{dom_id(@reviewed)}"

    within "##{dom_id(@first)}" do
      find("a[aria-label='#{I18n.t("transactions.review.mark.reviewed")}']").click
    end

    assert_no_selector "##{dom_id(@first)}"
    assert_selector "##{dom_id(@second)}"
    assert_not @first.transaction.reload.needs_review?
  end

  test "the header link opens the inbox" do
    visit transactions_url

    assert_selector "##{dom_id(@reviewed)}"
    click_on I18n.t("transactions.review.inbox_link", count: 2)

    assert_no_selector "##{dom_id(@reviewed)}"
    assert_selector "##{dom_id(@first)}"
    within "#transaction-search-filters" do
      assert_text I18n.t("transactions.review.statuses.needs_review")
    end
  end

  test "a transfer is one item, in the count and for a decision" do
    transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    sides = [ transfer.outflow_transaction, transfer.inflow_transaction ]
    sides.each { |side| side.update!(needs_review: true) }
    mark_reviewed = "a[aria-label='#{I18n.t("transactions.review.mark.reviewed")}']"

    visit transactions_url
    click_on I18n.t("transactions.review.inbox_link", count: 3)

    assert_no_selector "##{dom_id(@reviewed)}"
    assert_selector "turbo-frame[id^='entry_']", count: 3

    within("##{dom_id(transfer.outflow_transaction.entry)}") { find(mark_reviewed).click }

    assert_link I18n.t("transactions.review.inbox_link", count: 2)
    assert_selector "turbo-frame[id^='entry_']", count: 2
    assert sides.none? { |side| side.reload.needs_review? }
  end

  test "the drawer of a transfer switches the status of both sides" do
    transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    outflow_entry = transfer.outflow_transaction.entry

    visit transactions_url
    click_on outflow_entry.name
    within "dialog" do
      find("a[aria-label='#{I18n.t("transactions.review.mark.needs_review")}']").click
    end

    assert_selector "##{dom_id(outflow_entry)} a[aria-label='#{I18n.t("transactions.review.mark.reviewed")}']"
    assert transfer.outflow_transaction.reload.needs_review?
    assert transfer.inflow_transaction.reload.needs_review?
  end

  test "the filter menu lists the inbox" do
    visit transactions_url

    find("#transaction-filters-button").click
    within "#transaction-filters-menu" do
      click_button I18n.t("transactions.search.filters.review_status")
      check I18n.t("transactions.review.statuses.needs_review")
      click_button "Apply"
    end

    assert_no_selector "##{dom_id(@reviewed)}"
    assert_selector "##{dom_id(@first)}"
    assert_selector "##{dom_id(@second)}"
  end

  test "marking the selection as reviewed empties the inbox" do
    visit transactions_url(q: { review_status: [ "needs_review" ] })

    find("##{dom_id(@first, "selection")}").check
    find("##{dom_id(@second, "selection")}").check
    within "#entry-selection-bar" do
      find("button[title='#{I18n.t("transactions.selection_bar.mark_reviewed")}']").click
    end

    assert_no_selector "##{dom_id(@first)}"
    assert_no_selector "##{dom_id(@second)}"
    assert_not @first.transaction.reload.needs_review?
    assert_not @second.transaction.reload.needs_review?
  end

  test "the drawer switches the status" do
    visit transactions_url

    click_on @reviewed.name
    within "##{dom_id(@reviewed, :header)}" do
      find("a[aria-label='#{I18n.t("transactions.review.mark.needs_review")}']").click
    end

    # The list refreshes with the mark on the row the drawer was opened from.
    assert_selector "##{dom_id(@reviewed)} a[aria-label='#{I18n.t("transactions.review.mark.reviewed")}']"
    assert @reviewed.transaction.reload.needs_review?
  end
end
