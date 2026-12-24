# Sets the review status of one transaction (see Transaction::Reviewable).
class TransactionReviewsController < ApplicationController
  def update
    return head :not_found unless Current.family.transaction_review?

    entry = Current.accessible_entries.transactions.find(params[:transaction_id])
    return unless require_account_permission!(entry.account, :annotate, redirect_path: transaction_path(entry))

    status = params[:review_status].to_s
    return head :unprocessable_entity unless Transaction::REVIEW_STATUSES.include?(status)

    Transaction.where(id: entry.entryable_id).mark_all_review_status!(status, within: Current.annotatable_entries)

    redirect_back_or_to transactions_path
  end
end
