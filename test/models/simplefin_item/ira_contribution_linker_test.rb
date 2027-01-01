require "test_helper"

class SimplefinItem::IraContributionLinkerTest < ActiveSupport::TestCase
  AMOUNT = 1_200

  setup do
    @today = Date.current
    @family = families(:empty)
    @item = @family.simplefin_items.create!(name: "Example Brokerage", access_url: "https://example.com/access")
    @cash = link("Everyday Cash (1111)", Depository.new, id: "cash")
    @savings = link("Savings (2222)", Depository.new, id: "savings")
    @ira = link("Example Roth IRA (4321)", Investment.new(subtype: "roth_ira"), id: "ira")
    @rows = Hash.new { |hash, key| hash[key] = [] }
  end

  test "links the payment and the contribution without counting spending or income" do
    pay
    contribute
    period = Period.custom(start_date: @today - 5, end_date: @today)

    sync
    assert_equal [ 1, 1 ], [ @cash, @ira ].map { |account| account.entries.count }, "adds no line"

    transfer = payment.entryable.transfer
    assert transfer.confirmed?
    assert_equal contribution, transfer.inflow_transaction.entry
    assert_equal %w[funds_movement funds_movement], [ payment, contribution ].map { |entry| entry.entryable.kind }
    assert_nil payment.entryable.category

    statement = IncomeStatement.new(@family)
    assert_equal 0, statement.expense_totals(period: period).total
    assert_equal 0, statement.income_totals(period: period).total
  end

  test "reads a hidden account number and a payment text that says more" do
    pay description: "TRANSFERRED TO VS ZXX-XXX321-1 PRIOR CONTRIBUTION (Cash)"
    contribute description: "CASH CONTRIBUTION PRIOR YEAR (Cash)"
    sync

    assert payment.entryable.transfer.confirmed?
  end

  test "keeps the link over later syncs" do
    pay
    contribute
    sync
    transfer = payment.entryable.transfer
    sync

    assert_equal transfer, payment.entryable.transfer
    assert_equal "funds_movement", payment.entryable.kind
  end

  test "waits for the second line" do
    pay
    sync
    assert_nil payment.entryable.transfer

    contribute
    sync
    assert payment.entryable.transfer.confirmed?
  end

  test "confirms the suggested match of the same pair" do
    import
    pay
    contribute
    import
    suggestion = Transfer.create!(inflow_transaction: contribution.entryable, outflow_transaction: payment.entryable)
    sync

    assert suggestion.reload.confirmed?
    assert_equal "funds_movement", payment.entryable.kind
  end

  test "a link the user removes or rejects stays away" do
    pay
    contribute
    sync
    payment.entryable.transfer.destroy!
    sync
    assert_nil payment.entryable.transfer

    payment.entryable.update!(extra: payment.entryable.extra.except(SimplefinItem::ContributionMatching::MARKER))
    RejectedTransfer.create!(inflow_transaction: contribution.entryable, outflow_transaction: payment.entryable)
    sync
    assert_nil payment.entryable.transfer
  end

  test "leaves two payments that fit alone" do
    pay
    pay id: "other", from: "savings"
    contribute
    sync

    assert_unlinked
  end

  test "leaves a payment to another account alone" do
    pay description: "TRANSFERRED TO VS ZXX-XX9999-1 (Cash)"
    contribute
    sync

    assert_unlinked
  end

  test "leaves another amount or a distant day alone" do
    pay amount: AMOUNT - 1
    contribute
    pay id: "early", date: @today - 9
    sync

    assert_unlinked
  end

  test "leaves other deposits into the account alone" do
    pay
    contribute description: "TRANSFERRED FROM VS ZXX-XXX111-1 (Cash)"
    sync

    assert_unlinked
  end

  test "leaves a payment the user edited alone" do
    pay
    import
    payment.update!(user_modified: true)
    contribute
    sync

    assert_unlinked
  end

  private
    def link(name, accountable, id:)
      account = @family.accounts.create!(name: name, balance: 5_000, currency: "USD", accountable: accountable)
      simplefin_account = @item.simplefin_accounts.create!(
        name: name, account_id: id, account_type: "unknown", currency: "USD", current_balance: 5_000
      )
      AccountProvider.create!(account: account, provider: simplefin_account)
      account
    end

    def pay(id: "payment", from: "cash", amount: AMOUNT, date: @today - 2, description: "TRANSFERRED TO VS ZXX-XX4321-1 (Cash)")
      add_row(from, id: id, amount: -amount, date: date, description: description)
    end

    def contribute(description: "CASH CONTRIBUTION CURRENT YEAR (Cash)")
      add_row("ira", id: "contribution", amount: AMOUNT, date: @today - 1, description: description)
    end

    def add_row(account_id, id:, amount:, date:, description:)
      @rows[account_id] << {
        "id" => id, "amount" => amount.to_s, "posted" => date.to_time(:utc).to_i, "payee" => "Example", "description" => description, "memo" => ""
      }
    end

    def import
      @rows.each { |id, rows| @item.simplefin_accounts.find_by!(account_id: id).update!(raw_transactions_payload: rows) }
      SimplefinItem.find(@item.id).process_accounts
    end

    def sync
      import
      item = SimplefinItem.find(@item.id)
      item.stubs(:import_latest_simplefin_data)
      SimplefinItem::Syncer.new(item).perform_sync(item.syncs.create!)
    end

    def payment
      @cash.entries.find_by!(external_id: "simplefin_payment")
    end

    def contribution
      @ira.entries.find_by!(external_id: "simplefin_contribution")
    end

    def assert_unlinked
      assert_nil payment.entryable.transfer
      assert_nil contribution.entryable.transfer
      assert_equal %w[standard standard], [ payment, contribution ].map { |entry| entry.entryable.kind }
    end
end
