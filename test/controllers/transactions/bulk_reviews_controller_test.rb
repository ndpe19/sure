require "test_helper"

class Transactions::BulkReviewsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @user.family.update!(transaction_review: true)
    @entries = Array.new(2) { create_transaction(account: accounts(:depository)) }
    Transaction.where(id: @entries.map(&:entryable_id)).update_all(needs_review: true)
  end

  test "marks the selected transactions as reviewed" do
    untouched = create_transaction(account: accounts(:depository))
    untouched.transaction.update!(needs_review: true)

    post transactions_bulk_review_path, params: { bulk_review: { entry_ids: @entries.map(&:id), review_status: "reviewed" } }

    assert_redirected_to transactions_path
    assert_equal "2 transactions marked as reviewed", flash[:notice]
    assert @entries.none? { |entry| entry.transaction.reload.needs_review? }
    assert untouched.transaction.reload.needs_review?, "a transaction that was not selected stays in the inbox"
  end

  test "counts only the transactions that changed" do
    @entries.first.transaction.reload.update!(needs_review: false)

    post transactions_bulk_review_path, params: { bulk_review: { entry_ids: @entries.map(&:id), review_status: "reviewed" } }

    assert_equal "1 transaction marked as reviewed", flash[:notice]
  end

  test "covers the other side of a selected transfer and counts the transfer once" do
    transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    sides = [ transfer.outflow_transaction, transfer.inflow_transaction ]
    sides.each { |side| side.update!(needs_review: true) }

    post transactions_bulk_review_path, params: {
      bulk_review: { entry_ids: [ *@entries.map(&:id), transfer.outflow_transaction.entry.id ], review_status: "reviewed" }
    }

    assert_equal "3 transactions marked as reviewed", flash[:notice]
    assert sides.none? { |side| side.reload.needs_review? }
  end

  test "sends the selected transactions back to the inbox" do
    Transaction.where(id: @entries.map(&:entryable_id)).update_all(needs_review: false)

    post transactions_bulk_review_path, params: { bulk_review: { entry_ids: @entries.map(&:id), review_status: "needs_review" } }

    assert_equal "2 transactions marked as needs review", flash[:notice]
    assert @entries.all? { |entry| entry.transaction.reload.needs_review? }
  end

  test "ignores selected entries that are not transactions" do
    post transactions_bulk_review_path, params: { bulk_review: { entry_ids: [ entries(:valuation).id, entries(:trade).id ], review_status: "reviewed" } }

    assert_redirected_to transactions_path
    assert_equal "0 transactions marked as reviewed", flash[:notice]
  end

  test "refuses an unknown status" do
    post transactions_bulk_review_path, params: { bulk_review: { entry_ids: @entries.map(&:id), review_status: "done" } }

    assert_response :unprocessable_entity
    assert @entries.all? { |entry| entry.transaction.reload.needs_review? }
  end

  test "is not found while the family has transaction review off" do
    @user.family.update!(transaction_review: false)

    post transactions_bulk_review_path, params: { bulk_review: { entry_ids: @entries.map(&:id), review_status: "reviewed" } }

    assert_response :not_found
    assert @entries.all? { |entry| entry.transaction.reload.needs_review? }
  end

  # family_member holds full_control on the depository account and read_only
  # on the credit card (see account_shares.yml).
  test "leaves out transactions on a read-only share" do
    read_only_entry = create_transaction(account: accounts(:credit_card))
    read_only_entry.transaction.update!(needs_review: true)

    sign_in users(:family_member)
    post transactions_bulk_review_path, params: {
      bulk_review: { entry_ids: [ *@entries.map(&:id), read_only_entry.id ], review_status: "reviewed" }
    }

    assert_equal "2 transactions marked as reviewed", flash[:notice]
    assert @entries.none? { |entry| entry.transaction.reload.needs_review? }
    assert read_only_entry.transaction.reload.needs_review?
  end

  test "leaves out another family's transactions" do
    other_account = families(:empty).accounts.create!(name: "Other family account", balance: 0, currency: "USD", accountable: Depository.new)
    other_entry = create_transaction(account: other_account)
    other_entry.transaction.update!(needs_review: true)

    post transactions_bulk_review_path, params: { bulk_review: { entry_ids: [ other_entry.id ], review_status: "reviewed" } }

    assert_equal "0 transactions marked as reviewed", flash[:notice]
    assert other_entry.transaction.reload.needs_review?
  end
end
