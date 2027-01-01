require "test_helper"

class SimplefinItem::PlanContributionRecorderTest < ActiveSupport::TestCase
  PAID_ON = Date.new(2026, 12, 30)
  ARRIVED_ON = Date.new(2027, 1, 1)
  AMOUNT = 3_000

  setup do
    Security::Resolver.any_instance.stubs(:resolve).raises("no provider in tests")

    @family = families(:empty)
    @item = @family.simplefin_items.create!(name: "Example Brokerage", access_url: "https://example.com/access")
    @cash = link("Everyday Cash (1111)", Depository.new, id: "cash")
    @plan = link("Example 401K (4321)", Investment.new(subtype: "401k"), id: "plan")

    @plan.entries.create!(
      date: Date.new(2026, 12, 1), amount: 55_000, currency: "USD", name: "Start",
      entryable: Valuation.new(kind: "opening_anchor")
    )
    @payments = []
  end

  test "records the contribution on the day the money shows in the plan" do
    sync_on PAID_ON - 1, fund: 7_000
    pay
    sync_on PAID_ON, fund: 7_000
    assert_equal 0, plan_lines.count, "waits while the plan does not show the money"
    sync_on PAID_ON + 1, fund: 7_000
    assert_equal 0, plan_lines.count

    days = PAID_ON..(PAID_ON + 1)
    balances_before = plan_balances(days)
    assert_equal 2, balances_before.size
    sync_on ARRIVED_ON, fund: 10_000, index_price: 101

    contribution, purchase = plan_lines.order(:amount).to_a
    assert_equal [ -AMOUNT, ARRIVED_ON, "Contribution", false ], line(contribution)
    assert_equal [ AMOUNT, ARRIVED_ON, "Buy", true ], line(purchase)
    assert_equal "Purchase into core account (FDRXX)", purchase.name

    transfer = payment_entry.entryable.transfer
    assert transfer.confirmed?
    assert_equal contribution, transfer.inflow_transaction.entry
    assert_equal "funds_movement", payment_entry.entryable.kind
    assert_nil payment_entry.entryable.category

    assert_equal balances_before, plan_balances(days)
    assert_equal 60_500, @plan.balances.find_by!(date: ARRIVED_ON).end_balance
  end

  test "the payment stops counting as spending" do
    sync_through_arrival_without_recording
    period = Period.custom(start_date: PAID_ON, end_date: ARRIVED_ON)
    assert_equal AMOUNT, IncomeStatement.new(@family).expense_totals(period: period).total

    sync_on ARRIVED_ON, fund: 10_000

    assert_equal 0, IncomeStatement.new(@family.reload).expense_totals(period: period).total
  end

  test "later syncs add nothing and keep the payment a plain transfer" do
    sync_through_arrival
    ids = plan_lines.ids.sort

    sync_on ARRIVED_ON, fund: 10_000
    sync_on ARRIVED_ON + 1, fund: 10_000

    assert_equal ids, plan_lines.ids.sort
    assert_equal "funds_movement", payment_entry.entryable.kind
  end

  test "lines the user deletes do not come back" do
    sync_through_arrival
    plan_lines.to_a.each(&:destroy!)

    sync_on ARRIVED_ON + 1, fund: 10_000

    assert_equal 0, plan_lines.count
    assert_equal "standard", payment_entry.entryable.kind
  end

  test "accepts a dividend of the fund on the same day" do
    sync_through_arrival fund_after: 10_020

    assert_equal [ -AMOUNT, AMOUNT ], plan_lines.pluck(:amount).sort
  end

  test "leaves the payment alone when the rise is another amount" do
    sync_through_arrival fund_after: 9_500

    assert_untouched
  end

  test "leaves the payment alone when a sale in the plan could be the source" do
    sync_through_arrival shares_after: 470

    assert_untouched
  end

  test "ignores a rise from before the payment" do
    sync_on PAID_ON - 2, fund: 7_000
    sync_on PAID_ON - 1, fund: 10_000
    pay
    sync_on PAID_ON, fund: 10_000
    sync_on ARRIVED_ON, fund: 10_000

    assert_untouched
  end

  test "ignores a rise long after the payment" do
    sync_through_arrival arrived_on: PAID_ON + SimplefinItem::PlanContributionRecorder::SETTLEMENT_DAYS + 1

    assert_untouched
  end

  test "waits for a balance that includes the money" do
    sync_through_arrival balance_after: 57_000
    assert_untouched

    sync_on ARRIVED_ON + 1, fund: 10_000
    assert_equal [ ARRIVED_ON ], plan_lines.pluck(:date).uniq
  end

  test "does not add a contribution the user already entered" do
    sync_on PAID_ON, fund: 7_000
    pay
    @plan.entries.create!(date: PAID_ON, amount: -AMOUNT, currency: "USD", name: "By hand", entryable: Transaction.new)
    sync_on ARRIVED_ON, fund: 10_000

    assert_equal [ "By hand" ], plan_lines.pluck(:name)
    assert_equal "standard", payment_entry.entryable.kind
  end

  test "an old contribution of the same amount does not stand in the way" do
    old = @plan.entries.create!(date: PAID_ON - 60, amount: -AMOUNT, currency: "USD", name: "Last one", entryable: Transaction.new)
    attributes = old.reload.attributes
    sync_through_arrival

    assert_equal 3, plan_lines.count
    assert_equal attributes, old.reload.attributes
  end

  test "two payments that fit one rise are both left alone" do
    pay(id: "second")
    sync_through_arrival

    assert_untouched
  end

  test "leaves a payment the user edited or excluded" do
    sync_through_arrival_without_recording
    payment_entry.update!(user_modified: true)
    sync_on ARRIVED_ON, fund: 10_000

    assert_untouched
  end

  test "leaves the payment alone when two plans have that number" do
    link("Other 401K (4321)", Investment.new(subtype: "401k"), id: "other")
    sync_through_arrival

    assert_untouched
  end

  test "leaves the payment alone when no plan has that number" do
    @plan.update!(name: "Example 401K")
    simplefin_account("plan").update!(name: "Example 401K (9999)")
    sync_through_arrival

    assert_untouched
  end

  test "records an employee contribution" do
    sync_through_arrival description: "TRANSFERRED TO VS 123-454321-1 CUR YR PARTICPNT CON (Cash)"

    assert_equal [ "Employee contribution", "Purchase into core account (FDRXX)" ], plan_lines.order(:amount).pluck(:name)
    assert payment_entry.entryable.transfer.confirmed?
    assert_equal "funds_movement", payment_entry.entryable.kind
  end

  test "reads a plan number with hidden digits" do
    sync_through_arrival description: "TRANSFERRED TO VS XXX-XXX321-1 CUR YR PARTICPNT CON (Cash)"

    assert_equal 2, plan_lines.count
  end

  test "records employer and employee contributions that arrive together" do
    pay(id: "second", amount: 1_500, description: "TRANSFERRED TO VS 123-454321-1 CUR YR PARTICPNT CON (Cash)")
    sync_through_arrival fund_after: 11_500

    assert_equal [ [ -3_000, "Employer contribution" ], [ -1_500, "Employee contribution" ] ],
      plan_lines.where("entries.amount < 0").order(:amount).pluck(:amount, :name)
    assert_equal [ "confirmed" ], @cash.entries.where(source: "simplefin").map { |entry| entry.entryable.transfer&.status }.uniq

    sync_on ARRIVED_ON + 1, fund: 11_500
    assert_equal 4, plan_lines.count
  end

  test "ignores other transfers" do
    sync_through_arrival description: "TRANSFERRED TO VS 123-454321-1 (Cash)"

    assert_untouched
  end

  test "ignores a pending payment" do
    sync_through_arrival pending: true

    assert_untouched
  end

  test "saves nothing when past balances would change" do
    sync_through_arrival_without_recording
    without_purchase = Class.new(SimplefinItem::PlanContributionRecorder) do
      def self.name = superclass.name

      private
        def create_line(plan, label:, **attributes)
          super unless label == "Buy"
        end
    end

    travel_to ARRIVED_ON.to_time(:utc) + 19.hours do
      assert_difference -> { DebugLogEntry.where(source: without_purchase.name, level: "warn").count } do
        assert_empty without_purchase.new(SimplefinItem.find(@item.id)).call
      end
    end
    assert_untouched
    assert_not payment_entry.entryable.extra.key?(SimplefinItem::PlanContributionRecorder::MARKER)
  end

  test "an error does not stop the sync" do
    SimplefinAccount::Investments::CashArrivals.any_instance.stubs(:call).raises("broken")

    sync_through_arrival

    assert_untouched
    assert DebugLogEntry.exists?(source: "SimplefinItem::PlanContributionRecorder", level: "error")
  end

  private
    def link(name, accountable, id:)
      account = @family.accounts.create!(name: name, balance: 0, currency: "USD", accountable: accountable)
      simplefin_account = @item.simplefin_accounts.create!(
        name: name, account_id: id, account_type: "unknown", currency: "USD", current_balance: 0
      )
      AccountProvider.create!(account: account, provider: simplefin_account)
      account
    end

    def pay(id: "payment", amount: AMOUNT, description: "TRANSFERRED TO VS 123-454321-1 EMPLOYER CONTR (Cash)", pending: false)
      @payments << {
        "id" => id, "amount" => (-amount).to_s, "posted" => PAID_ON.to_time(:utc).to_i, "pending" => pending,
        "payee" => "Transferred to Employer Contr Cash", "description" => description, "memo" => ""
      }
    end

    # One sync as SimplefinItem::Syncer runs it, without the request, and then
    # the balances of both accounts.
    def sync_on(date, fund:, shares: 500, index_price: 100, balance: nil)
      travel_to date.to_time(:utc) + 18.hours do
        index_value = shares * index_price
        simplefin_account("plan").update!(
          current_balance: balance || fund + index_value,
          raw_holdings_payload: [
            { "id" => "h1", "symbol" => "FDRXX", "description" => "Example Core Fund", "shares" => fund.to_s, "market_value" => fund.to_s },
            { "id" => "h2", "symbol" => "INDX", "description" => "Example Index", "shares" => shares.to_s, "market_value" => index_value.to_s }
          ]
        )
        simplefin_account("cash").update!(current_balance: 5_000, raw_transactions_payload: @payments)

        item = SimplefinItem.find(@item.id)
        item.stubs(:import_latest_simplefin_data)
        SimplefinItem::Syncer.new(item).perform_sync(item.syncs.create!)

        [ @cash, @plan ].each do |account|
          Balance::Materializer.new(Account.find(account.id), strategy: :reverse).materialize_balances
        end
      end
    end

    def sync_through_arrival(fund_after: 10_000, shares_after: 500, balance_after: nil, arrived_on: ARRIVED_ON, **payment)
      sync_on PAID_ON - 1, fund: 7_000
      pay(**payment)
      sync_on PAID_ON, fund: 7_000
      sync_on arrived_on, fund: fund_after, shares: shares_after, balance: balance_after
    end

    def sync_through_arrival_without_recording
      recorder = SimplefinItem::PlanContributionRecorder
      recorder.any_instance.stubs(:call).returns([])
      sync_through_arrival
      recorder.any_instance.unstub(:call)
    end

    def simplefin_account(id)
      @item.simplefin_accounts.find_by!(account_id: id)
    end

    def plan_lines
      @plan.entries.where(entryable_type: "Transaction")
    end

    def payment_entry
      @cash.entries.find_by!(external_id: "simplefin_payment")
    end

    def line(entry)
      [ entry.amount, entry.date, entry.entryable.investment_activity_label, entry.excluded ]
    end

    def plan_balances(dates)
      @plan.balances.where(date: dates).order(:date).pluck(:date, :end_balance, :end_cash_balance)
    end

    def assert_untouched
      assert_equal 0, plan_lines.count
      assert_equal "standard", payment_entry.entryable.kind
      assert_nil payment_entry.entryable.transfer
    end
end
