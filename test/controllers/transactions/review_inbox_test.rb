require "test_helper"

# The review inbox on the pages that list transactions: the filter and its
# chip, the link with the count, the mark on a row and in the drawer, and the
# selection bar button (see Transaction::Reviewable).
class Transactions::ReviewInboxTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper
  include ActionView::RecordIdentifier

  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @family.update!(transaction_review: true)

    @waiting = create_transaction(name: "Waiting for review")
    @waiting.transaction.update!(needs_review: true)
    @reviewed = create_transaction(name: "Already reviewed")
  end

  test "the needs review filter lists the inbox and shows its chip" do
    get transactions_url(q: { review_status: [ "needs_review" ] })

    assert_response :success
    assert_select "turbo-frame##{dom_id(@waiting)}"
    assert_select "turbo-frame##{dom_id(@reviewed)}", count: 0
    assert_select "#transaction-search-filters li", text: /Needs review/
  end

  test "the reviewed filter lists everything outside the inbox" do
    get transactions_url(q: { review_status: [ "reviewed" ] })

    assert_response :success
    assert_select "turbo-frame##{dom_id(@waiting)}", count: 0
    assert_select "turbo-frame##{dom_id(@reviewed)}"
    assert_select "#transaction-search-filters li", text: /Reviewed/
  end

  test "an unknown review status is dropped" do
    get transactions_url(q: { review_status: [ "done" ] })

    assert_response :success
    assert_select "turbo-frame##{dom_id(@waiting)}"
    assert_select "turbo-frame##{dom_id(@reviewed)}"
    assert_select "#transaction-search-filters li", count: 0
  end

  # The page restores the last filters from the session, so a stored review
  # filter can arrive after an admin turned the setting off.
  test "the filter is dropped while transaction review is off" do
    @family.update!(transaction_review: false)

    get transactions_url(q: { review_status: [ "needs_review" ] })

    assert_response :success
    assert_select "turbo-frame##{dom_id(@waiting)}"
    assert_select "turbo-frame##{dom_id(@reviewed)}"
    assert_select "#transaction-search-filters li", count: 0
  end

  test "the header links to the inbox and counts what waits" do
    get transactions_url

    assert_response :success
    assert_select "header a[href=?]", transactions_path(q: { review_status: [ "needs_review" ] }), text: /1 to review/
  end

  test "the count leaves out what the inbox does not list" do
    excluded = create_transaction(name: "Excluded")
    excluded.transaction.update!(needs_review: true)
    excluded.update!(excluded: true)
    second = create_transaction(name: "Second waiting")
    second.transaction.update!(needs_review: true)

    get transactions_url

    assert_select "header a[href=?]", transactions_path(q: { review_status: [ "needs_review" ] }), text: /2 to review/
  end

  # The list shows a transfer with both sides in it as one row
  # (EntriesHelper#dedupe_transfer_entries).
  test "the count takes a transfer with two waiting sides as one" do
    transfer = create_waiting_transfer

    get transactions_url(q: { review_status: [ "needs_review" ] })

    assert_response :success
    assert_select "turbo-frame##{dom_id(@waiting)}"
    assert_select "turbo-frame##{dom_id(transfer.outflow_transaction.entry)}"
    assert_select "turbo-frame##{dom_id(transfer.inflow_transaction.entry)}", count: 0
    assert_select "header a", text: /2 to review/
  end

  test "the count keeps a transfer with one waiting side" do
    transfer = create_waiting_transfer
    transfer.outflow_transaction.update!(needs_review: false)

    get transactions_url(q: { review_status: [ "needs_review" ] })

    assert_response :success
    assert_select "turbo-frame##{dom_id(transfer.inflow_transaction.entry)}"
    assert_select "header a", text: /2 to review/
  end

  test "the header has no inbox link when nothing waits" do
    @waiting.transaction.update!(needs_review: false)

    get transactions_url

    assert_response :success
    assert_select "header a[href*=review_status]", count: 0
  end

  test "the page shows nothing of the inbox while transaction review is off" do
    @family.update!(transaction_review: false)

    get transactions_url

    assert_response :success
    assert_select "header a[href*=review_status]", count: 0
    assert_select "a[href=?]", transaction_review_path(@waiting, review_status: "reviewed"), count: 0
    assert_select "form[action=?]", transactions_bulk_review_path, count: 0
  end

  test "a waiting row carries the mark in the standard and the compact list" do
    [ false, true ].each do |compact|
      @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true, "transactions_compact" => compact))

      [ transactions_url, account_url(@waiting.account, tab: "activity") ].each do |url|
        get url

        assert_response :success
        assert_select "turbo-frame##{dom_id(@waiting)} a[data-turbo-method=patch][href=?]",
                      transaction_review_path(@waiting, review_status: "reviewed"), count: 1
        assert_select "turbo-frame##{dom_id(@reviewed)} a[data-turbo-method=patch][href*='/review']", count: 0
      end
    end
  end

  test "an excluded row carries no mark" do
    @waiting.update!(excluded: true)

    get transactions_url

    assert_response :success
    assert_select "turbo-frame##{dom_id(@waiting)}"
    assert_select "a[href=?]", transaction_review_path(@waiting, review_status: "reviewed"), count: 0
  end

  # family_member holds read_only on the credit card (see account_shares.yml).
  test "a read-only share sees no mark" do
    entry = create_transaction(name: "On a read-only share", account: accounts(:credit_card))
    entry.transaction.update!(needs_review: true)

    sign_in users(:family_member)
    get transactions_url

    assert_response :success
    assert_select "turbo-frame##{dom_id(entry)}"
    assert_select "a[href=?]", transaction_review_path(entry, review_status: "reviewed"), count: 0
  end

  test "the drawer shows the status and switches it" do
    get entry_url(@waiting)

    assert_response :success
    assert_select "##{dom_id(@waiting, :header)} a[data-turbo-method=patch][href=?]",
                  transaction_review_path(@waiting, review_status: "reviewed"), text: /Needs review/

    get entry_url(@reviewed)

    assert_response :success
    assert_select "##{dom_id(@reviewed, :header)} a[data-turbo-method=patch][href=?]",
                  transaction_review_path(@reviewed, review_status: "needs_review"), text: /Reviewed/
  end

  test "the drawer of a transfer shows that one side waits and marks both" do
    transfer = create_waiting_transfer
    outflow_entry, inflow_entry = transfer.outflow_transaction.entry, transfer.inflow_transaction.entry

    get transfer_url(transfer)

    assert_response :success
    assert_select "a[data-turbo-method=patch][href=?]", transaction_review_path(outflow_entry, review_status: "reviewed"), text: /Needs review/

    transfer.outflow_transaction.update!(needs_review: false)
    get transfer_url(transfer)

    assert_select "a[data-turbo-method=patch][href=?]", transaction_review_path(inflow_entry, review_status: "reviewed"), text: /Needs review/

    transfer.inflow_transaction.update!(needs_review: false)
    get transfer_url(transfer)

    assert_select "a[data-turbo-method=patch][href=?]", transaction_review_path(outflow_entry, review_status: "needs_review"), text: /Reviewed/
  end

  test "the drawer of a transfer has no review status while transaction review is off" do
    transfer = create_waiting_transfer
    @family.update!(transaction_review: false)

    get transfer_url(transfer)

    assert_response :success
    assert_select "a[data-turbo-method=patch][href*=?]", "/review", count: 0
  end

  test "the selection bar offers to mark the selection as reviewed" do
    [ transactions_url, account_url(@waiting.account, tab: "activity") ].each do |url|
      get url

      assert_response :success
      assert_select "form[action=?]", transactions_bulk_review_path do
        assert_select "input[type=hidden][name=?][value=reviewed]", "bulk_review[review_status]"
        assert_select "button[data-bulk-select-scope-param=bulk_review][data-bulk-select-target=reviewButton]"
      end
    end
  end

  test "the filter menu offers the review filter with the active status checked" do
    get filters_transactions_url(q: { review_status: [ "needs_review" ] }), headers: { "Turbo-Frame" => "transaction-filters" }

    assert_response :success
    assert_select "#transaction-filters-menu button[data-id=?]", "review_status_filter"
    assert_select "input[type=checkbox][name='q[review_status][]'][value=needs_review][checked]"
    assert_select "input[type=checkbox][name='q[review_status][]'][value=reviewed]:not([checked])"
  end

  test "the filter menu has no review filter while transaction review is off" do
    @family.update!(transaction_review: false)

    get filters_transactions_url(q: { review_status: [ "needs_review" ] }), headers: { "Turbo-Frame" => "transaction-filters" }

    assert_response :success
    assert_select "#transaction-filters-menu button[data-id=?]", "review_status_filter", count: 0
    assert_select "input[name='q[review_status][]']", count: 0
  end

  # Those pages keep their own search parameters, which do not read the filter.
  test "the account and merchant pages do not offer the review filter" do
    [ activity_filters_account_url(@waiting.account), merchant_url(merchants(:netflix)) ].each do |url|
      get url, headers: { "Turbo-Frame" => "account-activity-filter-menu" }

      assert_response :success
      assert_select "button[data-id=?]", "date_filter"
      assert_select "button[data-id=?]", "review_status_filter", count: 0
    end
  end

  private
    def create_waiting_transfer
      create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250).tap do |transfer|
        [ transfer.outflow_transaction, transfer.inflow_transaction ].each { |side| side.update!(needs_review: true) }
      end
    end
end
