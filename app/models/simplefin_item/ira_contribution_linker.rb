# Links a contribution to an IRA with the payment it came from, as a transfer
# that is not spending. SimpleFIN sends both lines: the payment in the cash
# account ("TRANSFERRED TO VS <IRA number> ...") and the contribution in the
# IRA ("CASH CONTRIBUTION CURRENT YEAR"). Left alone, the payment counts as
# spending, and it still does once the suggested match is confirmed by hand,
# as an investment contribution.
#
# No line is added. A pair that is not the only one possible is left as it is.
class SimplefinItem::IraContributionLinker
  include SimplefinItem::ContributionMatching

  CONTRIBUTION_PATTERN = /\ACASH CONTRIBUTION (?:CURRENT|PRIOR) YEAR\b/i
  PAYMENT_PATTERN = /\ATRANSFERRED TO VS\s+(?<number>#{ACCOUNT_NUMBER.source})(?!\S)/i

  # The days between the two lines that automatic matching also allows.
  DATE_WINDOW = 4

  # Returns the transfers it confirmed.
  def call
    entries = recent_entries.to_a
    contributions = entries.select { |entry| contribution?(entry) }
    return [] if contributions.empty?

    payments = entries.select { |entry| payment?(entry) }

    contributions.filter_map do |contribution|
      matches = payments.select { |payment| pair?(contribution, payment) }
      next unless matches.one? && contributions.one? { |other| pair?(other, matches.first) }

      link(contribution, matches.first)
    end
  rescue => e
    report("IRA contributions could not be checked: #{e.class} - #{e.message}", level: "error")
    []
  end

  private
    def contribution?(entry)
      entry.amount.negative? && entry.account.investment? &&
        CONTRIBUTION_PATTERN.match?(description(entry)) && undecided?(entry)
    end

    def payment?(entry)
      entry.amount.positive? && PAYMENT_PATTERN.match?(description(entry)) && undecided?(entry)
    end

    def pair?(contribution, payment)
      payment.amount == -contribution.amount && payment.currency == contribution.currency &&
        payment.account_id != contribution.account_id &&
        (payment.date - contribution.date).abs <= DATE_WINDOW &&
        number_of?(contribution.account, PAYMENT_PATTERN.match(description(payment))[:number]) &&
        free_to_link?(contribution, payment)
    end

    # Not in a transfer yet, or in the unconfirmed suggestion of this same pair.
    def free_to_link?(contribution, payment)
      transfers = [ contribution, payment ].filter_map { |entry| entry.entryable.transfer }.uniq
      return !rejected?(contribution, payment) if transfers.empty?

      transfers.one? && transfers.first.pending? &&
        transfers.first.inflow_transaction_id == contribution.entryable_id &&
        transfers.first.outflow_transaction_id == payment.entryable_id
    end

    # A confirmed transfer the user removed leaves no rejection behind.
    def rejected?(contribution, payment)
      handled?(payment) ||
        RejectedTransfer.exists?(inflow_transaction_id: contribution.entryable_id, outflow_transaction_id: payment.entryable_id)
    end

    def link(contribution, payment)
      attempt(payment, contribution.account, contribution_entry_id: contribution.id) do
        Transaction.where(id: [ contribution.entryable_id, payment.entryable_id ]).order(:id).lock.load
        [ contribution, payment ].each(&:reload)
        next unless contribution?(contribution) && payment?(payment) && pair?(contribution, payment)

        keeping_balances(contribution.account, payment.account) do
          mark_handled!(payment)
          confirm_without_spending!(
            Transfer.find_or_create_by!(inflow_transaction: contribution.entryable, outflow_transaction: payment.entryable)
          )
        end
      end
    end
end
