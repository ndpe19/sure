require "test_helper"

# A split hands the review status on (Transaction#take_review_status_from), so
# it never takes a transaction out of the review inbox unseen.
class Transaction::ReviewSplitTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:dylan_family)
    @family.accounts.each { |account| account.entries.delete_all }

    @entry = create_transaction(amount: 100, name: "Grocery Store")
    @splits = [ { name: "Groceries", amount: 60 }, { name: "Household", amount: 40 } ]
  end

  test "the parts of a waiting transaction wait in its place" do
    @entry.transaction.update!(needs_review: true)

    parts = @entry.split!(@splits)

    assert parts.all? { |part| part.transaction.reload.awaiting_review? }
    assert_not @entry.transaction.reload.awaiting_review?, "the hidden parent is outside the inbox"
    assert_equal parts.map(&:entryable_id).sort, inbox_ids.sort
  end

  test "the parts of a reviewed transaction are reviewed" do
    parts = @entry.split!(@splits)

    assert parts.none? { |part| part.transaction.reload.needs_review? }
    assert_empty inbox_ids
  end

  test "the parts of a transaction a person sent back keep that decision" do
    @entry.transaction.mark_review_status!("needs_review")

    parts = @entry.split!(@splits)

    assert parts.all? { |part| part.transaction.reload.locked?(:needs_review) }
  end

  test "a split that locks its own fields keeps those locks" do
    @entry.transaction.mark_review_status!("needs_review")

    part = @entry.split!(
      [ { name: "Groceries", amount: 100, category_id: categories(:food_and_drink).id } ],
      lock_attributes: true
    ).first.transaction.reload

    assert part.locked?(:category_id)
    assert part.locked?(:needs_review)
  end

  test "undoing a split sends the parent back to the inbox while a part still waits" do
    @entry.transaction.update!(needs_review: true)
    @entry.split!(@splits).first.transaction.mark_review_status!("reviewed")

    @entry.reload.unsplit!

    assert @entry.transaction.reload.awaiting_review?
    assert_equal [ @entry.entryable_id ], inbox_ids
  end

  test "undoing a split of reviewed parts leaves the parent reviewed" do
    @entry.transaction.update!(needs_review: true)
    @entry.split!(@splits).each { |part| part.transaction.mark_review_status!("reviewed") }

    @entry.reload.unsplit!

    assert_not @entry.transaction.reload.needs_review?
    assert_empty inbox_ids
  end

  test "undoing a split keeps a person's decision to send a part back" do
    @entry.split!(@splits).first.transaction.mark_review_status!("needs_review")

    @entry.reload.unsplit!

    transaction = @entry.transaction.reload
    assert transaction.awaiting_review?
    assert transaction.locked?(:needs_review)
  end

  test "an excluded part does not send the parent back to the inbox" do
    @entry.transaction.update!(needs_review: true)
    kept, left_out = @entry.split!(@splits)
    kept.transaction.mark_review_status!("reviewed")
    left_out.update!(excluded: true)

    @entry.reload.unsplit!

    assert_not @entry.transaction.reload.needs_review?
  end

  test "editing a split keeps reviewed parts reviewed" do
    @entry.transaction.update!(needs_review: true)
    @entry.split!(@splits).each { |part| part.transaction.mark_review_status!("reviewed") }

    assert @entry.reload.resplit!([ { name: "Groceries", amount: 70 }, { name: "Household", amount: 30 } ])

    assert_empty inbox_ids
  end

  test "editing a split keeps waiting parts in the inbox" do
    @entry.transaction.update!(needs_review: true)
    @entry.split!(@splits)

    assert @entry.reload.resplit!([ { name: "Groceries", amount: 70 }, { name: "Household", amount: 30 } ])

    assert_equal @entry.child_entries.reload.map(&:entryable_id).sort, inbox_ids.sort
    assert_equal 2, inbox_ids.size
  end

  private
    def inbox_ids
      Transaction::Search.new(@family, filters: { review_status: [ "needs_review" ] }).transactions_scope.pluck(:id)
    end
end
