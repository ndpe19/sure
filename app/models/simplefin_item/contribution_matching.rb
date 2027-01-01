# What the recorders of retirement contributions share: reading Fidelity's
# payment text, finding the account it names, and saving only what leaves the
# daily balances as they were.
module SimplefinItem::ContributionMatching
  # Also the longest a confirmed Transfer may span.
  LOOKBACK_DAYS = 30

  # Fidelity hides part of a number ("ZXX-XXX221-1") and adds a one-digit
  # suffix to most.
  ACCOUNT_NUMBER = /[A-Z\d][A-Z\d-]*\d/

  # Fewer visible digits than this name no account.
  MIN_VISIBLE_DIGITS = 3

  # Marks a handled payment in Transaction#extra, so what the user deletes or
  # unlinks afterwards does not come back.
  MARKER = "recorded_contribution".freeze

  class BalancesChanged < StandardError; end

  def initialize(simplefin_item)
    @simplefin_item = simplefin_item
  end

  private
    attr_reader :simplefin_item

    delegate :family, to: :simplefin_item

    def recent_entries
      Entry.where(account_id: accounts.map(&:id), entryable_type: "Transaction", source: "simplefin")
        .where(date: LOOKBACK_DAYS.days.ago.to_date..)
        .excluding_pending
        .excluding_split_parents
        .includes(:account, :entryable)
        .order(:date, :id)
    end

    # Neither the user nor a transfer has decided what this line is.
    def undecided?(entry)
      transaction = entry.entryable

      !entry.protected_from_sync? && transaction.kind == "standard" &&
        !transaction.locked?(:kind) && !transaction.locked?(:category_id)
    end

    def description(entry)
      entry.entryable.extra.to_h.dig("simplefin", "description").to_s.strip
    end

    # SimpleFIN ends an account name with the last four digits of its number.
    def number_of?(account, number)
      digits = number.sub(/-\d\z/, "")[/\d+\z/].to_s.last(4)

      digits.length >= MIN_VISIBLE_DIGITS && masks_by_account_id[account.id].any? { |mask| mask.end_with?(digits) }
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

    def handled?(payment)
      payment.entryable.extra.to_h.key?(MARKER)
    end

    def mark_handled!(payment)
      transaction = payment.entryable
      transaction.update!(extra: transaction.extra.to_h.merge(MARKER => { "recorded_on" => Date.current.iso8601 }))
    end

    # Money moved to the owner's own retirement account is not spending.
    def confirm_without_spending!(transfer)
      transfer.confirm!
      transfer.update_investment_contribution!(false)
      transfer
    end

    # Runs the block in a transaction and returns its result, or rolls back and
    # raises when a day of one of the accounts ends up with another balance.
    def keeping_balances(*accounts)
      before = accounts.map { |account| balance_series(account) }
      result = yield
      raise BalancesChanged unless accounts.map { |account| balance_series(account) } == before

      result
    end

    # Every day of the account, from a fresh record: the calculator keeps the
    # entries it has read.
    def balance_series(account)
      Balance::ReverseCalculator.new(Account.find(account.id)).calculate.map do |day|
        [ day.date, day.balance.round(4), day.cash_balance.round(4) ]
      end
    end

    # Runs the block for one payment in its own savepoint, so a failure leaves
    # the payment for the user to see and does not stop the sync.
    def attempt(payment, account, **metadata)
      result = Transfer.transaction(requires_new: true) { yield }
      report("Recorded a contribution", account: account, payment: payment, **metadata) if result
      result
    rescue BalancesChanged
      report("Contribution not recorded: it would change past balances", level: "warn", account: account, payment: payment, **metadata)
      nil
    rescue => e
      report("Contribution not recorded: #{e.class} - #{e.message}", level: "error", account: account, payment: payment, **metadata)
      nil
    end

    def report(message, level: "info", account: nil, payment: nil, **metadata)
      DebugLogEntry.capture(
        category: "provider_sync",
        level: level,
        message: message,
        source: self.class.name,
        provider_key: "simplefin",
        family: family,
        account: account,
        account_provider: account&.account_providers&.find_by(provider_type: "SimplefinAccount"),
        metadata: { simplefin_item_id: simplefin_item.id, payment_entry_id: payment&.id, **metadata }.compact
      )
    end
end
