require "test_helper"

class Transaction::ReviewableTest < ActiveSupport::TestCase
  include EntriesTestHelper

  test "a transaction counts as reviewed until something sends it to the inbox" do
    transaction = create_transaction.transaction

    assert_not transaction.needs_review?
    assert_not transaction.awaiting_review?
    assert_equal "reviewed", transaction.review_status
  end

  test "mark_review_status! moves a transaction in and out of the inbox" do
    transaction = create_transaction.transaction

    assert transaction.mark_review_status!("needs_review"), "the status changed"
    assert transaction.reload.awaiting_review?
    assert_equal "needs_review", transaction.review_status

    assert transaction.mark_review_status!("reviewed"), "the status changed back"
    assert_not transaction.reload.awaiting_review?
    assert_equal "reviewed", transaction.review_status
  end

  test "mark_review_status! reports an unchanged status" do
    transaction = create_transaction.transaction

    assert_not transaction.mark_review_status!("reviewed")
  end

  # A "Mark as reviewed" rule skips locked transactions, so the lock is what
  # keeps a transaction the person sent back to the inbox in it.
  test "mark_review_status! locks the status against rules" do
    transaction = create_transaction.transaction
    assert_not transaction.locked?(:needs_review)

    transaction.mark_review_status!("needs_review")

    assert transaction.reload.locked?(:needs_review)
  end

  test "mark_review_status! keeps the other locks" do
    transaction = create_transaction.transaction
    transaction.lock_attr!(:category_id)

    transaction.mark_review_status!("reviewed")

    assert transaction.reload.locked?(:category_id)
    assert transaction.locked?(:needs_review)
  end

  # The transactions list and its totals are cached on the entry's version.
  test "mark_review_status! touches the entry" do
    entry = create_transaction
    entry.update_columns(updated_at: 1.day.ago)

    entry.transaction.mark_review_status!("needs_review")

    assert_operator entry.reload.updated_at, :>, 1.minute.ago
  end

  test "mark_review_status! refuses an unknown status" do
    transaction = create_transaction.transaction

    assert_raises(ArgumentError) { transaction.mark_review_status!("done") }
    assert_not transaction.reload.needs_review?
  end

  test "an excluded transaction never waits for review" do
    entry = create_transaction
    entry.transaction.mark_review_status!("needs_review")

    entry.update!(excluded: true)

    assert_not entry.transaction.awaiting_review?
    assert_equal "reviewed", entry.transaction.review_status
  end

  test "mark_all_review_status! counts the transactions that changed" do
    waiting = Array.new(2) { create_transaction.transaction.tap { |transaction| transaction.mark_review_status!("needs_review") } }
    reviewed = create_transaction.transaction

    changed = Transaction.where(id: [ *waiting, reviewed ].map(&:id)).mark_all_review_status!("reviewed", within: families(:dylan_family).entries)

    assert_equal 2, changed
    assert Transaction.where(id: waiting.map(&:id)).none?(&:needs_review?)
    assert reviewed.reload.locked?(:needs_review)
  end

  test "mark_all_review_status! covers the other side of a transfer within the given entries" do
    transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    sides = [ transfer.outflow_transaction, transfer.inflow_transaction ]
    sides.each { |side| side.update!(needs_review: true) }
    selected = Transaction.where(id: transfer.inflow_transaction_id)

    changed = selected.mark_all_review_status!("reviewed", within: accounts(:credit_card).entries)

    assert_equal 1, changed
    assert transfer.outflow_transaction.reload.needs_review?, "a side outside the given entries keeps its status"

    changed = selected.mark_all_review_status!("reviewed", within: families(:dylan_family).entries)

    assert_equal 1, changed
    assert sides.none? { |side| side.reload.needs_review? }
  end

  test "listed_row_count takes a transfer with both sides in the relation as one" do
    transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    single = create_transaction.transaction
    both_sides = [ transfer.outflow_transaction_id, transfer.inflow_transaction_id ]

    assert_equal 1, Transaction.where(id: both_sides).listed_row_count
    assert_equal 2, Transaction.where(id: [ *both_sides, single.id ]).listed_row_count
    assert_equal 2, Transaction.where(id: [ transfer.outflow_transaction_id, single.id ]).listed_row_count
  end
end
