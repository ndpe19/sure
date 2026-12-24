class AddTransactionReview < ActiveRecord::Migration[8.1]
  # Build the index without blocking writes to large transactions tables.
  disable_ddl_transaction!

  def change
    add_column :transactions, :needs_review, :boolean, default: false, null: false
    # Only the few rows waiting for review are worth indexing.
    add_index :transactions, :needs_review,
      name: "index_transactions_on_needs_review_true",
      where: "needs_review = true",
      algorithm: :concurrently

    add_column :families, :transaction_review, :boolean, default: false, null: false
  end
end
