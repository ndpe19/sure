require "test_helper"

class Transaction::TransferableTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @transfer = create_transfer(from_account: accounts(:depository), to_account: accounts(:credit_card), amount: 250)
    @outflow, @inflow = @transfer.outflow_transaction, @transfer.inflow_transaction
    @single = create_transaction.transaction
  end

  test "one_row_per_transfer keeps the outflow side of a transfer with both sides in the relation" do
    assert_equal [ @outflow, @single ].to_set, Transaction.where(id: [ @outflow, @inflow, @single ]).one_row_per_transfer.to_set
  end

  test "one_row_per_transfer keeps the only side of a transfer in the relation" do
    assert_equal [ @inflow, @single ].to_set, Transaction.where(id: [ @inflow, @single ]).one_row_per_transfer.to_set
    assert_equal [ @outflow, @single ].to_set, Transaction.where(id: [ @outflow, @single ]).one_row_per_transfer.to_set
  end

  test "one_row_per_transfer drops the rows that the lists drop" do
    relation = Transaction.where(id: [ @outflow, @inflow, @single ])
    listed = Object.new.extend(EntriesHelper).dedupe_transfer_entries(relation.map(&:entry))

    assert_equal listed.map(&:entryable_id).to_set, relation.one_row_per_transfer.pluck(:id).to_set
  end
end
