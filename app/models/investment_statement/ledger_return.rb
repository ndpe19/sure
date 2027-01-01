# The gain of accounts whose balances do not follow from their entries day by
# day: an imported history states a balance for each day, or a provider without
# Trades (SimpleFIN) records a purchase as a Transaction. There,
# balances.net_market_flows also holds purchases and holdings that were only
# listed late, and a contribution can post on another day than the balance that
# includes it, so no sum of daily gains is right.
#
# Over a whole period none of that matters: the gain is the value at the end,
# less the value at the start, less the money added in between. That money is
# what the Contributions card counts (InvestmentStatement::Totals). Dividends
# stay in the gain, because these accounts seldom say which purchase one paid
# for.
#
# A contribution dated in the period whose balance only rises after it still
# counts as a loss until the balance catches up.
class InvestmentStatement::LedgerReturn
  # The labels a provider without Trades puts on a Transaction that turned
  # cash into holdings or back.
  UNTRADED_MOVE_LABELS = %w[Buy Sell Reinvestment].freeze

  # A day that opens further than this from the last close was restated.
  STEP_TOLERANCE = 0.01

  Result = Data.define(:start_value, :added_capital, :gain)

  # account_ids are trusted to be the family's own.
  def initialize(family, account_ids:, date_range:)
    @family = family
    @account_ids = account_ids
    @date_range = date_range
    @last_day = [ date_range.end, Date.current ].min
  end

  # The accounts among account_ids to measure this way in the period.
  def account_ids
    @measured_account_ids ||= @account_ids.empty? ? [] : find_measured_account_ids
  end

  # added_capital weighs each amount by the part of the period it was there.
  # Every figure is in the family's currency.
  def call
    results = account_ids.empty? ? [] : Account.where(id: account_ids).filter_map { |account| measure(account) }

    Result.new(
      start_value: results.sum(0.to_d, &:start_value),
      added_capital: results.sum(0.to_d, &:added_capital),
      gain: results.sum(0.to_d, &:gain)
    )
  end

  private
    attr_reader :family, :date_range, :last_day

    def measure(account)
      balances = account.balances.where(currency: account.currency).order(:date)
      closing = balances.where(date: date_range).last
      return unless closing

      before = balances.where(date: ...date_range.begin).last
      # With no balance before the period, what the first one closes at arrived
      # that day, along with everything that posted by then.
      opening = before || balances.where(date: date_range).first
      flows = InvestmentStatement::Totals
        .new(family, account_ids: [ account.id ], date_range: date_range, currency: account.currency)
        .net_flows_by_date
      flows = flows.select { |date, _| date > opening.date } unless before

      added = flows.sum(0.to_d) { |date, amount| amount * weight(date) }
      added += opening.end_balance * weight(opening.date) unless before
      opening_rate = rate(account.currency, date_range.begin)

      Result.new(
        start_value: before ? before.end_balance * opening_rate : 0.to_d,
        added_capital: added * opening_rate,
        gain: (closing.end_balance - opening.end_balance - flows.values.sum(0.to_d)) * rate(account.currency, last_day)
      )
    end

    def weight(date)
      days = (last_day - date_range.begin).to_i + 1
      return 0.to_d unless days.positive?

      [ (last_day - date).to_i + 1, 0 ].max.to_d / days
    end

    def rate(currency, date)
      ExchangeRate.rates_for([ currency ], to: family.currency, date: date).fetch(currency).to_d
    end

    # Accounts with a balance in the period that opens at another value than the
    # one before it closed at, or with an untraded move. Excluded entries count
    # here, because the balance still applied them.
    def find_measured_account_ids
      ActiveRecord::Base.connection.select_values(
        ActiveRecord::Base.sanitize_sql_array([
          <<~SQL.squish,
            SELECT b.account_id
            FROM balances b
            JOIN accounts a ON a.id = b.account_id AND a.currency = b.currency
            JOIN LATERAL (
              SELECT pb.end_balance
              FROM balances pb
              WHERE pb.account_id = b.account_id
                AND pb.currency = b.currency
                AND pb.date < b.date
              ORDER BY pb.date DESC
              LIMIT 1
            ) previous ON TRUE
            WHERE b.account_id IN (:account_ids)
              AND b.date BETWEEN :start_date AND :end_date
              AND ABS(b.start_balance - previous.end_balance) > :tolerance
            UNION
            SELECT entries.account_id
            FROM entries
            JOIN transactions ON transactions.id = entries.entryable_id
            WHERE entries.entryable_type = 'Transaction'
              AND entries.account_id IN (:account_ids)
              AND entries.date BETWEEN :start_date AND :end_date
              AND transactions.investment_activity_label IN (:labels)
              AND NOT (#{Transaction.pending_sql("transactions")})
          SQL
          {
            account_ids: @account_ids, start_date: date_range.begin, end_date: date_range.end,
            tolerance: STEP_TOLERANCE, labels: UNTRADED_MOVE_LABELS
          }
        ])
      )
    end
end
