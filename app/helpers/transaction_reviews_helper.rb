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
end
