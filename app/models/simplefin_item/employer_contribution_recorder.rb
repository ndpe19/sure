# Records an employer contribution to a workplace plan that SimpleFIN only
# reports from the paying side. Fidelity sends the payment ("TRANSFERRED TO VS
# <plan number> EMPLOYER CONTR") as a transaction of the cash account, but for
# the plan it sends holdings and no transactions. Left alone, the payment
# counts as spending and the money as an investment gain.
#
# Once the plan's core fund shows the money, two lines are added to the plan:
# the contribution, linked to the payment as a transfer, and the purchase of
# the core fund. Both are needed. Balances of a linked account are worked out
# backwards from today, where the money is already a holding, so a contribution
# without its purchase lowers every earlier day by its amount.
#
# Whatever is not clear is left as it is, for the user to see.
class SimplefinItem::EmployerContributionRecorder
  PAYMENT_PATTERN = /\ATRANSFERRED TO VS\s+(?<number>\d[\d-]*)\s+EMPLOYER CONTR\b/i

  # Also the longest a confirmed Transfer may span.
  LOOKBACK_DAYS = 30

  # How long after the payment the money may take to show in the plan. Two
  # contributions of one amount closer together than this cannot be told apart.
  SETTLEMENT_DAYS = 10

  # Marks a handled payment in Transaction#extra, so lines the user deletes
  # afterwards are not added again.
  MARKER = "employer_contribution".freeze

  class BalancesChanged < StandardError; end

  def initialize(simplefin_item)
    @simplefin_item = simplefin_item
  end

  # Returns the transfers it created.
  def call
    open_payments.group_by { |payment| plan_for(payment) }.flat_map do |plan, payments|
      plan ? record_for_plan(plan, payments) : []
    end
  rescue => e
    report("Employer contributions could not be checked: #{e.class} - #{e.message}", level: "error")
    []
  end

  private
    attr_reader :simplefin_item

    delegate :family, to: :simplefin_item

    def record_for_plan(plan, payments)
      return [] unless holdings_only?(plan) && balance_includes_holdings?(plan, tolerance: payments.map(&:amount).min / 2)

      arrivals = SimplefinAccount::Investments::CashArrivals.new(plan, since: LOOKBACK_DAYS.days.ago.to_date).call

      payments.filter_map do |payment|
        arrival = arrivals.find { |candidate| in_time?(candidate, payment) && candidate.covers?(payment.amount) }
        next if arrival.nil?
        # One rise and two payments it could be: no telling which one it was.
        next if payments.many? { |other| in_time?(arrival, other) && arrival.covers?(other.amount) }

        record(payment, plan, arrival)
      end
    end

    def open_payments
      Entry.where(account_id: accounts.map(&:id), entryable_type: "Transaction", source: "simplefin")
        .where(date: LOOKBACK_DAYS.days.ago.to_date..)
        .where("entries.amount > 0")
        .excluding_pending
        .excluding_split_parents
        .includes(:account, :entryable)
        .order(:date, :id)
        .select { |entry| open?(entry) }
    end

    # Untouched by the user and not part of a transfer, confirmed or suggested.
    def open?(entry)
      transaction = entry.entryable

      plan_number(entry).present? &&
        !entry.protected_from_sync? &&
        transaction.kind == "standard" &&
        !transaction.locked?(:kind) && !transaction.locked?(:category_id) &&
        transaction.transfer.nil? &&
        !transaction.extra.to_h.key?(MARKER)
    end

    def plan_number(entry)
      description = entry.entryable.extra.to_h.dig("simplefin", "description").to_s.strip
      PAYMENT_PATTERN.match(description)&.[](:number)
    end

    # The one plan whose account number ends like the number in the payment.
    # SimpleFIN gives the last four digits in the account name; the payment adds
    # a one-digit suffix ("-1") to the number.
    def plan_for(payment)
      ending = plan_number(payment).sub(/-\d\z/, "").delete("-").last(4)

      plans = accounts.select do |account|
        account.investment? && account.id != payment.account_id &&
          account.currency == payment.currency && masks_by_account_id[account.id].include?(ending)
      end
      plans.first if plans.one?
    end

    def accounts
      @accounts ||= linked_simplefin_accounts.map(&:current_account).uniq
    end

    def linked_simplefin_accounts
      @linked_simplefin_accounts ||= SimplefinAccount.where(simplefin_item_id: simplefin_item.id)
        .includes(:account, account_provider: :account).select(&:current_account)
    end

    def masks_by_account_id
      @masks_by_account_id ||= linked_simplefin_accounts.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |simplefin_account, masks|
        account = simplefin_account.current_account
        masks[account.id] |= [ simplefin_account.name, account.name ].filter_map { |name| name.to_s[/(?<!\d)(\d{4})\)?\s*\z/, 1] }
      end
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
      transfer = Transfer.transaction(requires_new: true) do
        # Syncs of one connection can overlap. The plan's row lock lets one in
        # at a time, and the payment is read again behind it.
        plan.lock!
        payment.entryable.lock!
        payment.reload
        next if !open?(payment) || already_entered?(plan, payment, arrival)

        balances_before = [ plan, payment.account ].map { |account| balance_series(account) }
        transfer = create_lines(payment, plan, arrival)
        balances_after = [ plan, payment.account ].map { |account| balance_series(account) }
        raise BalancesChanged unless balances_after == balances_before

        transfer
      end

      report("Recorded an employer contribution", account: plan, payment: payment, arrival: arrival) if transfer
      transfer
    rescue BalancesChanged
      report("Employer contribution not recorded: it would change past balances", level: "warn", account: plan, payment: payment, arrival: arrival)
      nil
    rescue => e
      report("Employer contribution not recorded: #{e.class} - #{e.message}", level: "error", account: plan, payment: payment, arrival: arrival)
      nil
    end

    def create_lines(payment, plan, arrival)
      contribution, purchase_name, notes = I18n.with_locale(family.locale) do
        scope = "simplefin_item.employer_contribution_recorder"
        [ I18n.t("contribution_name", scope: scope), I18n.t("purchase_name", scope: scope, fund: arrival.fund), I18n.t("notes", scope: scope) ]
      end

      inflow = create_line(plan, name: contribution, notes: notes, amount: -payment.amount, date: arrival.date, label: "Contribution")
      # Excluded from reports, which would count it a second time; balances
      # still apply it.
      create_line(plan, name: purchase_name, notes: notes, amount: payment.amount, date: arrival.date, label: "Buy", excluded: true)

      outflow = payment.entryable
      outflow.update!(extra: outflow.extra.to_h.merge(MARKER => { "recorded_on" => Date.current.iso8601 }))

      transfer = Transfer.create!(inflow_transaction: inflow.entryable, outflow_transaction: outflow, status: "confirmed")
      transfer.confirm!
      # Money moved to the owner's own plan is not spending.
      transfer.update_investment_contribution!(false)
      transfer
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

    # Every day of the account, from a fresh record: the calculator keeps the
    # entries it has read.
    def balance_series(account)
      Balance::ReverseCalculator.new(Account.find(account.id)).calculate.map do |day|
        [ day.date, day.balance.round(4), day.cash_balance.round(4) ]
      end
    end

    def report(message, level: "info", account: nil, payment: nil, arrival: nil)
      DebugLogEntry.capture(
        category: "provider_sync",
        level: level,
        message: message,
        source: self.class.name,
        provider_key: "simplefin",
        family: family,
        account: account,
        account_provider: account&.account_providers&.find_by(provider_type: "SimplefinAccount"),
        metadata: { simplefin_item_id: simplefin_item.id, payment_entry_id: payment&.id, arrival_date: arrival&.date }.compact
      )
    end
end
