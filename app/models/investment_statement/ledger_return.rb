# The gain of accounts whose balances do not follow from their entries day by
# day: an imported history states a balance for each day, or a provider without
# Trades (SimpleFIN) records a purchase as a Transaction. There,
# balances.net_market_flows also holds purchases and holdings that were only
# listed late, and a contribution can post on another day than the balance that
# includes it, so no sum of daily gains is right.
#
# The gain is the value at the end, less the value at the start, less the money
# added in between, read from the balances that were stated
# (InvestmentStatement::StatedSeries). That money is what the Contributions card
# counts (InvestmentStatement::Totals). Dividends stay in the gain, because
# these accounts seldom say which purchase one paid for.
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

  # The first day in the period on which one of these accounts held anything.
  def held_from
    series.filter_map { |_account, days| days.find { |day| day.open.nonzero? || day.close.nonzero? }&.date }.min
  end

  # added_capital weighs each amount by the part of the time since measured_from
  # it was there. Every figure is in the family's currency.
  def call(measured_from: date_range.begin)
    results = series.map { |account, days| measure(account, days, measured_from) }

    Result.new(
      start_value: results.sum(0.to_d, &:start_value),
      added_capital: results.sum(0.to_d, &:added_capital),
      gain: results.sum(0.to_d, &:gain)
    )
  end

  private
    attr_reader :family, :date_range, :last_day

    # [[account, days], ...] for the accounts with a balance by the end.
    def series
      @series ||= begin
        accounts = account_ids.empty? ? [] : Account.where(id: account_ids).to_a
        accounts
          .map { |account| [ account, InvestmentStatement::StatedSeries.new(account, date_range: date_range).days ] }
          .reject { |_account, days| days.empty? }
      end
    end

    def measure(account, days, measured_from)
      opening_rate = rate(account.currency, date_range.begin)

      Result.new(
        start_value: days.first.open * opening_rate,
        added_capital: days.sum(0.to_d) { |day| (day.arrived + day.flow) * weight(day.date, measured_from) } * opening_rate,
        gain: days.sum(0.to_d, &:gain) * rate(account.currency, last_day)
      )
    end

    def weight(date, measured_from)
      days = (last_day - measured_from).to_i + 1
      return 0.to_d unless days.positive?

      [ (last_day - date).to_i + 1, 0 ].max.to_d / days
    end

    def rate(currency, date)
      ExchangeRate.rates_for([ currency ], to: family.currency, date: date).fetch(currency).to_d
    end

    # Accounts with a balance in the period that opens at another value than the
    # one before it closed at, or with an untraded move on any date: that says
    # how the provider reports the account, so a period without a purchase is
    # measured as the ones around it are. Excluded entries count here, because
    # the balance still applied them. An account that received or sent
    # securities stays out: only the daily reading values those. A cash account's
    # balances never record market gains, so it is always measured this way.
    def find_measured_account_ids
      ActiveRecord::Base.connection.select_values(
        ActiveRecord::Base.sanitize_sql_array([
          <<~SQL.squish,
            SELECT measured.account_id
            FROM (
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
              AND transactions.investment_activity_label IN (:labels)
              AND NOT (#{Transaction.pending_sql("transactions")})
            UNION
            SELECT accounts.id
            FROM accounts
            WHERE accounts.id IN (:account_ids)
              AND accounts.accountable_type IN (:cash_types)
            ) measured
            WHERE NOT EXISTS (
              SELECT 1
              FROM entries
              JOIN trades ON trades.id = entries.entryable_id
              WHERE entries.account_id = measured.account_id
                AND entries.date BETWEEN :start_date AND :end_date
                AND #{Portfolio::DailyReturns.journal_sql(entry: "entries", trade: "trades")}
            )
          SQL
          {
            account_ids: @account_ids, start_date: date_range.begin, end_date: date_range.end,
            tolerance: STEP_TOLERANCE, labels: UNTRADED_MOVE_LABELS,
            cash_types: Account::PortfolioMembership::CASH_TYPES
          }
        ])
      )
    end
end
