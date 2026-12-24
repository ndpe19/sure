require "test_helper"

class TransactionReviewsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @user.family.update!(transaction_review: true)
    @entry = create_transaction(account: accounts(:depository))
    @entry.transaction.update!(needs_review: true)
  end

  test "marks a transaction as reviewed and returns to the list" do
    patch transaction_review_path(@entry, review_status: "reviewed")

    assert_redirected_to transactions_path
    assert_not @entry.transaction.reload.needs_review?
    assert @entry.transaction.locked?(:needs_review)
  end

  test "returns to the page the request came from" do
    patch transaction_review_path(@entry, review_status: "reviewed"),
      headers: { "HTTP_REFERER" => transactions_url(q: { review_status: [ "needs_review" ] }) }

    assert_redirected_to transactions_url(q: { review_status: [ "needs_review" ] })
  end

  test "sends a reviewed transaction back to the inbox" do
    @entry.transaction.update!(needs_review: false)

    patch transaction_review_path(@entry, review_status: "needs_review")

    assert_redirected_to transactions_path
    assert @entry.transaction.reload.needs_review?
  end

  # The list shows both sides of a transfer as one row.
  test "a decision about one side of a transfer covers the other side" do
    transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    sides = [ transfer.outflow_transaction, transfer.inflow_transaction ]
    sides.each { |side| side.update!(needs_review: true) }

    patch transaction_review_path(transfer.outflow_transaction.entry, review_status: "reviewed")

    assert sides.none? { |side| side.reload.needs_review? }
    assert sides.all? { |side| side.locked?(:needs_review) }

    patch transaction_review_path(transfer.inflow_transaction.entry, review_status: "needs_review")

    assert sides.all? { |side| side.reload.needs_review? }
  end

  # family_member holds full_control on the depository account and read_only
  # on the credit card (see account_shares.yml).
  test "leaves the other side of a transfer alone on a read-only share" do
    transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    [ transfer.outflow_transaction, transfer.inflow_transaction ].each { |side| side.update!(needs_review: true) }

    sign_in users(:family_member)
    patch transaction_review_path(transfer.outflow_transaction.entry, review_status: "reviewed")

    assert_not transfer.outflow_transaction.reload.needs_review?
    assert transfer.inflow_transaction.reload.needs_review?
    assert_not transfer.inflow_transaction.locked?(:needs_review)
  end

  test "refuses an unknown status" do
    patch transaction_review_path(@entry, review_status: "done")

    assert_response :unprocessable_entity
    assert @entry.transaction.reload.needs_review?
  end

  test "is not found while the family has transaction review off" do
    @user.family.update!(transaction_review: false)

    patch transaction_review_path(@entry, review_status: "reviewed")

    assert_response :not_found
    assert @entry.transaction.reload.needs_review?
  end

  test "a read-write share may review" do
    entry = create_transaction(account: accounts(:credit_card))
    entry.transaction.update!(needs_review: true)
    account_shares(:credit_card_shared_with_member).update!(permission: "read_write")

    sign_in users(:family_member)
    patch transaction_review_path(entry, review_status: "reviewed")

    assert_redirected_to transactions_path
    assert_not entry.transaction.reload.needs_review?
  end

  test "a read-only share may not review" do
    entry = create_transaction(account: accounts(:credit_card))
    entry.transaction.update!(needs_review: true)

    sign_in users(:family_member)
    patch transaction_review_path(entry, review_status: "reviewed")

    assert_redirected_to transaction_path(entry)
    assert_equal I18n.t("accounts.not_authorized"), flash[:alert]
    assert entry.transaction.reload.needs_review?
  end

  test "is not found for a transaction on an account the user cannot see" do
    entry = create_transaction(account: accounts(:investment))
    entry.transaction.update!(needs_review: true)

    sign_in users(:family_member)
    patch transaction_review_path(entry, review_status: "reviewed")

    assert_response :not_found
    assert entry.transaction.reload.needs_review?
  end

  test "is not found for another family's transaction" do
    families(:empty).update!(transaction_review: true)
    other_account = families(:empty).accounts.create!(name: "Other family account", balance: 0, currency: "USD", accountable: Depository.new)
    other_entry = create_transaction(account: other_account)
    other_entry.transaction.update!(needs_review: true)

    patch transaction_review_path(other_entry, review_status: "reviewed")

    assert_response :not_found
    assert other_entry.transaction.reload.needs_review?
  end
end
