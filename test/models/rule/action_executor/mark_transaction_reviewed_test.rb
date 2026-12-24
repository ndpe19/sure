require "test_helper"

class Rule::ActionExecutor::MarkTransactionReviewedTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @family = families(:empty)
    @family.update!(transaction_review: true)
    @account = @family.accounts.create!(name: "Rule test", balance: 1000, currency: "USD", accountable: Depository.new)
    @merchant = @family.merchants.create!(name: "Netflix", type: "FamilyMerchant")
  end

  test "takes a matching transaction out of the review inbox" do
    matching = create_transaction(date: Date.current, account: @account, merchant: @merchant)
    other = create_transaction(date: Date.current, account: @account)
    Transaction.where(id: [ matching.transaction.id, other.transaction.id ]).update_all(needs_review: true)

    build_rule.apply

    assert_not matching.transaction.reload.needs_review?
    assert other.transaction.reload.needs_review?, "a transaction the rule does not match stays in the inbox"
  end

  test "records the change as the rule's" do
    entry = create_transaction(date: Date.current, account: @account, merchant: @merchant)
    entry.transaction.update!(needs_review: true)

    build_rule.apply

    enrichment = entry.transaction.data_enrichments.find_by!(attribute_name: "needs_review")
    assert_equal "rule", enrichment.source
  end

  test "leaves a transaction a person sent back to the inbox" do
    entry = create_transaction(date: Date.current, account: @account, merchant: @merchant)
    entry.transaction.mark_review_status!("needs_review")

    build_rule.apply

    assert entry.transaction.reload.needs_review?
  end

  test "re-applying the rule over the locks marks that transaction reviewed" do
    entry = create_transaction(date: Date.current, account: @account, merchant: @merchant)
    entry.transaction.mark_review_status!("needs_review")

    build_rule.apply(ignore_attribute_locks: true)

    assert_not entry.transaction.reload.needs_review?
  end

  test "is offered only to a family with transaction review on" do
    assert_includes offered_action_keys, "mark_transaction_reviewed"

    @family.update!(transaction_review: false)

    assert_not_includes offered_action_keys, "mark_transaction_reviewed"
  end

  test "a rule that already has the action keeps it after the setting is turned off" do
    rule = build_rule
    @family.update!(transaction_review: false)

    assert_includes rule.registry.action_executors.map(&:key), "mark_transaction_reviewed"
    assert_instance_of Rule::ActionExecutor::MarkTransactionReviewed, rule.actions.first.executor
    assert_equal "Mark as reviewed", rule.actions.first.executor.label
  end

  private
    def build_rule
      Rule.create!(
        family: @family,
        resource_type: "transaction",
        effective_date: 1.day.ago.to_date,
        conditions: [ Rule::Condition.new(condition_type: "transaction_merchant", operator: "=", value: @merchant.id) ],
        actions: [ Rule::Action.new(action_type: "mark_transaction_reviewed") ]
      )
    end

    def offered_action_keys
      Rule.new(family: @family, resource_type: "transaction").registry.action_executors.map(&:key)
    end
end
