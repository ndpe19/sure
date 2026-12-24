require "test_helper"

# The cached transaction row (TransactionsHelper#transaction_row_cache_key)
# draws the review mark, so the mark must follow the status and the setting.
class Transactions::ReviewBadgeCacheTest < ActionView::TestCase
  include TransactionsHelper, EntriesTestHelper

  setup do
    Current.session = Session.create!(user: users(:family_admin))
    Current.family.update!(transaction_review: true)

    @accessible_account_ids = Current.user.accessible_accounts.pluck(:id).to_set
    @split_parent_entry_ids = Set.new

    @entry = create_transaction(name: "Waiting for review")
    @entry.transaction.update!(needs_review: true)
    @review_path = transaction_review_path(@entry, review_status: "reviewed")

    # The test environment uses :null_store, which would make every assertion
    # below pass without exercising the cache.
    controller.perform_caching = true
    controller.cache_store = ActiveSupport::Cache::MemoryStore.new
  end

  test "marking the transaction reviewed renders the row without the mark" do
    assert_includes render_row, @review_path

    @entry.transaction.mark_review_status!("reviewed")

    assert_not_includes render_row, @review_path
  end

  test "turning the setting off renders the row without the mark" do
    assert_includes render_row, @review_path

    Current.family.update!(transaction_review: false)

    assert_not_includes render_row, @review_path
  end

  test "excluding the transaction renders the row without the mark" do
    assert_includes render_row, @review_path

    @entry.update!(excluded: true)

    assert_not_includes render_row, @review_path
  end

  # The row of a transfer stands for both sides; a list drops the inflow one
  # (EntriesHelper#dedupe_transfer_entries).
  test "a transfer row carries the mark while its other side waits" do
    transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    @entry = transfer.outflow_transaction.entry
    other_side = transfer.inflow_transaction.entry
    review_path = transaction_review_path(other_side, review_status: "reviewed")

    assert_not_includes render_row, review_path

    transfer.inflow_transaction.update!(needs_review: true)
    assert_includes render_row, review_path

    other_side.reload.update!(excluded: true)
    assert_not_includes render_row, review_path
  end

  test "a transfer row leaves out a waiting side the user may only read" do
    transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    transfer.inflow_transaction.update!(needs_review: true)
    @entry = transfer.outflow_transaction.entry

    Current.session = Session.create!(user: users(:family_member))

    assert_not_includes render_row, transaction_review_path(transfer.inflow_transaction.entry, review_status: "reviewed")
  end

  test "the review filter is offered only while the setting is on" do
    assert_includes transaction_search_filters.map { |filter| filter[:key] }, "review_status_filter"

    Current.family.update!(transaction_review: false)

    assert_not_includes transaction_search_filters.map { |filter| filter[:key] }, "review_status_filter"
  end

  private
    def render_row
      render(partial: "transactions/transaction", locals: { entry: @entry.reload, balance_trend: nil, view_ctx: "global" })
    end
end
