class Rule::ActionExecutor::MarkTransactionReviewed < Rule::ActionExecutor
  def label
    "Mark as reviewed"
  end

  def execute(transaction_scope, value: nil, ignore_attribute_locks: false, rule_run: nil)
    scope = transaction_scope.where(needs_review: true)
    # A person's own decision locks the status (Transaction#mark_review_status!).
    scope = scope.enrichable(:needs_review) unless ignore_attribute_locks

    count_modified_resources(scope) do |txn|
      txn.enrich_attribute(:needs_review, false, source: "rule", ignore_locks: ignore_attribute_locks)
    end
  end
end
