# Records employer and employee contributions to a workplace plan that
# SimpleFIN only reports from the paying side. Fidelity sends the payment
# ("TRANSFERRED TO VS <plan number> EMPLOYER CONTR", "... CUR YR PARTICPNT
# CON") as a transaction of the cash account, but for the plan it sends
# holdings and no transactions. Left alone, the payment counts as spending and
# the money as an investment gain.
#
# Once the plan's core fund shows the money, two lines are added to the plan:
# the contribution, linked to the payment as a transfer, and the purchase of
# the core fund. Both are needed. Balances of a linked account are worked out
# backwards from today, where the money is already a holding, so a contribution
# without its purchase lowers every earlier day by its amount.
#
# Whatever is not clear is left as it is, for the user to see.
class SimplefinItem::PlanContributionRecorder
  include SimplefinItem::ContributionMatching

  PAYMENT_PATTERN = /\ATRANSFERRED TO VS\s+(?<number>#{ACCOUNT_NUMBER.source})\s+(?:(?<employer>EMPLOYER CONTR)|(?:[A-Z]+\s+YR\s+)?PARTIC\w*\s+CON\w*)\b/i

  # How long after the payment the money may take to show in the plan. Two
  # contributions of one amount closer together than this cannot be told apart.
  SETTLEMENT_DAYS = 10

  # Returns the transfers it created.
  def call
    open_payments.group_by { |payment| plan_for(payment) }.flat_map do |plan, payments|
      plan ? record_for_plan(plan, payments) : []
    end
  rescue => e
    report("Plan contributions could not be checked: #{e.class} - #{e.message}", level: "error")
    []
  end

  private
    def record_for_plan(plan, payments)
      return [] unless holdings_only?(plan) && balance_includes_holdings?(plan, tolerance: payments.map(&:amount).min / 2)

      arrivals = SimplefinAccount::Investments::CashArrivals.new(plan, since: LOOKBACK_DAYS.days.ago.to_date).call
      recorded = Set.new

      arrivals.flat_map do |arrival|
        waiting = payments.reject { |payment| recorded.include?(payment) }
        payments_in(arrival, waiting).filter_map do |payment|
          transfer = record(payment, plan, arrival)
          recorded << payment if transfer
          transfer
        end
      end
    end

    # The payments this rise of the core fund is made of: the only one of that
    # amount, or all of them when they arrived together, as an employer and an
    # employee contribution of one day do.
    def payments_in(arrival, payments)
      payments = payments.select { |payment| in_time?(arrival, payment) }
      fitting = payments.select { |payment| arrival.covers?(payment.amount) }
      return fitting if fitting.one?
      # One rise and two payments it could be: no telling which one it was.
      return [] if fitting.any? || payments.empty?

      arrival.covers?(payments.sum(&:amount)) ? payments : []
    end

    def open_payments
      recent_entries.where("entries.amount > 0").select { |entry| open?(entry) }
    end

    def open?(entry)
      PAYMENT_PATTERN.match?(description(entry)) && undecided?(entry) &&
        entry.entryable.transfer.nil? && !handled?(entry)
    end

    # The one plan the payment names.
    def plan_for(payment)
      number = PAYMENT_PATTERN.match(description(payment))[:number]

      plans = accounts.select do |account|
        account.investment? && account.id != payment.account_id &&
          account.currency == payment.currency && number_of?(account, number)
      end
      plans.first if plans.one?
    end

    # A plan that also sends transactions would report the contribution itself.
    def holdings_only?(plan)
      !plan.entries.exists?(entryable_type: "Transaction", source: "simplefin")
    end

    # A balance read before the holdings does not have the money yet. It would
    # make the plan look short by the contribution, so wait for the next sync.
    def balance_includes_holdings?(plan, tolerance:)
      rows = plan.holdings.where.not(account_provider_id: nil).where(currency: plan.currency)
      holdings_value = rows.where(date: rows.maximum(:date)).sum(:amount)

      plan.current_anchor_balance >= holdings_value - tolerance
    end

    def in_time?(arrival, payment)
      arrival.date.between?(payment.date, payment.date + SETTLEMENT_DAYS)
    end

    # The plan already has this money as a line: one the user entered and did
    # not link, or one that explains the same rise of the core fund.
    def already_entered?(plan, payment, arrival)
      inflows = plan.entries.where(entryable_type: "Transaction")
        .where("entries.amount < 0")
        .where(date: (payment.date - LOOKBACK_DAYS)..(arrival.date + LOOKBACK_DAYS))
        .includes(:entryable)

      inflows.any? do |inflow|
        explains_arrival = (inflow.date - arrival.date).abs <= SETTLEMENT_DAYS && arrival.covers?(-inflow.amount)
        explains_arrival || (inflow.amount == -payment.amount && !inflow.entryable.transfer&.confirmed?)
      end
    end

    def record(payment, plan, arrival)
      attempt(payment, plan, arrival_date: arrival.date) do
        # Syncs of one connection can overlap. The plan's row lock lets one in
        # at a time, and the payment is read again behind it.
        plan.lock!
        payment.entryable.lock!
        payment.reload
        next if !open?(payment) || already_entered?(plan, payment, arrival)

        keeping_balances(plan, payment.account) { create_lines(payment, plan, arrival) }
      end
    end

    def create_lines(payment, plan, arrival)
      source = PAYMENT_PATTERN.match(description(payment))[:employer] ? "employer" : "employee"
      contribution, purchase_name, notes = I18n.with_locale(family.locale) do
        scope = "simplefin_item.plan_contribution_recorder"
        [ I18n.t("#{source}_contribution_name", scope: scope), I18n.t("purchase_name", scope: scope, fund: arrival.fund), I18n.t("notes", scope: scope) ]
      end

      inflow = create_line(plan, name: contribution, notes: notes, amount: -payment.amount, date: arrival.date, label: "Contribution")
      # Excluded from reports, which would count it a second time; balances
      # still apply it.
      create_line(plan, name: purchase_name, notes: notes, amount: payment.amount, date: arrival.date, label: "Buy", excluded: true)

      mark_handled!(payment)
      confirm_without_spending!(
        Transfer.create!(inflow_transaction: inflow.entryable, outflow_transaction: payment.entryable, status: "confirmed")
      )
    end

    def create_line(plan, label:, **attributes)
      locks = %w[kind category_id investment_activity_label].index_with { Time.current }

      plan.entries.create!(
        currency: plan.currency,
        user_modified: true,
        entryable: Transaction.new(kind: "funds_movement", investment_activity_label: label, locked_attributes: locks),
        **attributes
      )
    end
end
