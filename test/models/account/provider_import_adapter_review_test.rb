require "test_helper"

# Which imported transactions go to the review inbox (Transaction::Reviewable).
class Account::ProviderImportAdapterReviewTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:depository)
    @family = @account.family
    @adapter = Account::ProviderImportAdapter.new(@account)
  end

  test "a new transaction goes to the inbox of a family with transaction review on" do
    @family.update!(transaction_review: true)

    entry = import(external_id: "simplefin_new")

    assert entry.transaction.reload.awaiting_review?
    assert_not entry.transaction.locked?(:needs_review), "a rule may still mark it reviewed"
  end

  test "a new transaction counts as reviewed while transaction review is off" do
    entry = import(external_id: "simplefin_new")

    assert_not entry.transaction.reload.needs_review?
  end

  test "a new pending transaction goes to the inbox too" do
    @family.update!(transaction_review: true)

    entry = import(external_id: "simplefin_pending", extra: { "simplefin" => { "pending" => true } })

    assert entry.transaction.reload.awaiting_review?
  end

  test "syncing a reviewed transaction again keeps it reviewed" do
    @family.update!(transaction_review: true)
    entry = import(external_id: "simplefin_again")
    entry.transaction.mark_review_status!("reviewed")

    assert_no_difference "@account.entries.count" do
      import(external_id: "simplefin_again", name: "Coffee Shop - Updated")
    end

    assert_not entry.transaction.reload.needs_review?
  end

  test "the booked version of a reviewed pending transaction stays reviewed" do
    @family.update!(transaction_review: true)
    pending_entry = import(external_id: "simplefin_pending", date: Date.current - 2.days, extra: { "simplefin" => { "pending" => true } })
    pending_entry.transaction.mark_review_status!("reviewed")

    posted_entry = import(external_id: "simplefin_posted", extra: { "simplefin" => { "pending" => false } })

    assert_equal pending_entry.id, posted_entry.id
    assert_not posted_entry.transaction.reload.needs_review?
  end

  # The person typed it in before the bank delivered it: they have seen it.
  test "a manual transaction the sync claims stays reviewed" do
    @family.update!(transaction_review: true)
    manual_entry = @account.entries.create!(date: Date.current, amount: 42.50, currency: "USD", name: "Coffee Shop", entryable: Transaction.new)

    entry = import(external_id: "simplefin_claims_manual")

    assert_equal manual_entry.id, entry.id
    assert_not entry.transaction.reload.needs_review?
  end

  private
    def import(external_id:, name: "Coffee Shop", date: Date.current, extra: nil)
      @adapter.import_transaction(
        external_id: external_id,
        amount: 42.50,
        currency: "USD",
        date: date,
        name: name,
        source: "simplefin",
        extra: extra
      )
    end
end
