require "test_helper"

class Transaction::ReviewStatusSearchTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:dylan_family)
    @family.accounts.each { |account| account.entries.delete_all }

    @waiting = create_transaction(name: "Waiting")
    @waiting.transaction.update!(needs_review: true)
    @reviewed = create_transaction(name: "Reviewed")
  end

  test "needs_review lists the review inbox" do
    assert_equal [ @waiting.transaction.id ], search_ids([ "needs_review" ])
  end

  test "reviewed lists everything outside the inbox" do
    assert_equal [ @reviewed.transaction.id ], search_ids([ "reviewed" ])
  end

  test "both statuses together, none or an unknown one list everything" do
    everything = [ @waiting, @reviewed ].map { |entry| entry.transaction.id }.sort

    assert_equal everything, search_ids(%w[needs_review reviewed]).sort
    assert_equal everything, search_ids([]).sort
    assert_equal everything, search_ids([ "done" ]).sort
  end

  test "an excluded transaction is outside the inbox" do
    @waiting.update!(excluded: true)

    assert_empty search_ids([ "needs_review" ])
    assert_equal [ @waiting, @reviewed ].map { |entry| entry.transaction.id }.sort, search_ids([ "reviewed" ]).sort
  end

  test "the filter combines with the other filters" do
    other_account_entry = create_transaction(name: "Other account", account: accounts(:credit_card))
    other_account_entry.transaction.update!(needs_review: true)

    ids = Transaction::Search.new(@family, filters: { review_status: [ "needs_review" ], accounts: [ accounts(:credit_card).name ] })
      .transactions_scope.pluck(:id)

    assert_equal [ other_account_entry.transaction.id ], ids
  end

  # The cached totals are keyed on the filters, so the inbox must not be
  # served the totals of the unfiltered list.
  test "the filter is part of the totals cache key" do
    unfiltered = Transaction::Search.new(@family, filters: {}).cache_key_base
    filtered = Transaction::Search.new(@family, filters: { review_status: [ "needs_review" ] }).cache_key_base

    assert_not_equal unfiltered, filtered
  end

  private
    def search_ids(review_status)
      Transaction::Search.new(@family, filters: { review_status: review_status }).transactions_scope.pluck(:id)
    end
end
