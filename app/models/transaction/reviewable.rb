# A family that turns on transaction review (families.transaction_review) gets
# a review inbox. Transactions a bank sync creates start in it (see
# Account::ProviderImportAdapter#import_transaction) and leave when a person or
# a rule marks them reviewed. Everything else counts as reviewed: manual
# entries, file imports and the history from before the setting was turned on.
module Transaction::Reviewable
  extend ActiveSupport::Concern

  REVIEW_STATUSES = %w[needs_review reviewed].freeze

  # An excluded entry asks for no attention (a stale pending the sync set
  # aside, a row someone left out of reports), so it never waits for review.
  # Expects `transactions` and `entries` in the query.
  AWAITING_REVIEW_SQL = "transactions.needs_review = true AND entries.excluded = false".freeze

  class_methods do
    # Applies a person's decision to every transaction in the relation.
    #
    # @param status [String] one of REVIEW_STATUSES
    # @return [Integer] how many transactions changed status
    def mark_all_review_status!(status)
      transaction do
        all.find_each.count { |reviewable| reviewable.mark_review_status!(status) }
      end
    end
  end

  def awaiting_review?
    needs_review? && !entry.excluded?
  end

  # @return [String] one of REVIEW_STATUSES
  def review_status
    awaiting_review? ? "needs_review" : "reviewed"
  end

  # A split hands the review status on: to each part when it is made, and back
  # to the parent when it is undone (Entry#split!, Entry#unsplit!). Without
  # this a split would take a transaction out of the inbox unseen. The result
  # waits when any source does, and keeps the lock of a person's decision.
  #
  # @param sources [Transaction, Array<Transaction>]
  def take_review_status_from(sources)
    waiting = Array(sources).select(&:awaiting_review?)
    locked_at = waiting.filter_map { |source| source.locked_attributes["needs_review"] }.first

    self.needs_review = waiting.any?
    self.locked_attributes = locked_attributes.merge("needs_review" => locked_at) if locked_at
  end

  # Records a person's decision. The lock makes it final for rules: without it
  # a "Mark as reviewed" rule would take a transaction the person sent back to
  # the inbox out of it again on its next run.
  #
  # @param status [String] one of REVIEW_STATUSES
  # @return [Boolean] whether the status changed
  def mark_review_status!(status)
    status = status.to_s
    raise ArgumentError, "Unknown review status: #{status}" unless REVIEW_STATUSES.include?(status)

    needed_review = needs_review?
    update!(
      needs_review: status == "needs_review",
      locked_attributes: locked_attributes.merge("needs_review" => Time.current)
    )

    needs_review? != needed_review
  end
end
