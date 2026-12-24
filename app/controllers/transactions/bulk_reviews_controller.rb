# Sets the review status of the transactions selected in a list (see
# Transaction::Reviewable).
class Transactions::BulkReviewsController < ApplicationController
  def create
    return head :not_found unless Current.family.transaction_review?

    status = bulk_review_params[:review_status].to_s
    return head :unprocessable_entity unless Transaction::REVIEW_STATUSES.include?(status)

    # Reviewing is an annotation, like a category or a tag: entries on
    # read-only shares and unshared accounts are left out.
    transaction_ids = Current.annotatable_entries.transactions
                             .where(id: bulk_review_params[:entry_ids])
                             .pluck(:entryable_id)
    changed = Transaction.where(id: transaction_ids).mark_all_review_status!(status)

    redirect_back_or_to transactions_path, notice: t(".#{status}", count: changed)
  end

  private
    def bulk_review_params
      params.require(:bulk_review).permit(:review_status, entry_ids: [])
    end
end
