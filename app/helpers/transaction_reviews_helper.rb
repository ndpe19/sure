module TransactionReviewsHelper
  # Single source of truth for how each review status renders: the row and
  # drawer badge (_review_badge.html.erb), the filter and its chip.
  REVIEW_STATUS_PRESENTATION = {
    "needs_review" => { tone: :warning, icon: "scan-eye" },
    "reviewed" => { tone: :success, icon: "check-check" }
  }.freeze

  def review_status_tone(status)
    REVIEW_STATUS_PRESENTATION.fetch(status, REVIEW_STATUS_PRESENTATION["reviewed"])[:tone]
  end

  def review_status_icon(status)
    REVIEW_STATUS_PRESENTATION.fetch(status, REVIEW_STATUS_PRESENTATION["reviewed"])[:icon]
  end

  # The entry whose review status the badge of +entry+ shows. A transfer is
  # one item: its row and its drawer stand for both sides, and marking one
  # marks the other (Transaction::Reviewable.mark_all_review_status!). So the
  # badge shows a side that still waits, among those the user may annotate.
  def review_badge_entry(entry)
    transaction = entry.entryable
    return entry unless (transfer = transaction.transfer)

    other_side = transaction.transfer_as_outflow ? transfer.inflow_transaction : transfer.outflow_transaction
    sides = [ entry, other_side.entry ].select { |side| can_annotate_account?(side.account) }

    sides.find { |side| side.entryable.awaiting_review? } || sides.first || entry
  end
end
