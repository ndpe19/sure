# The daily value of one account from the balances somebody stated for it: a
# valuation (an imported balance history, a provider's reported total) or a
# day for which the provider listed its holdings.
#
# For the accounts InvestmentStatement::LedgerReturn measures, the days in
# between are only derived from entries that do not add up to the balance, so
# they wander away from the truth and jump back at the next stated day. Read as
# returns, those jumps are gains and losses nobody had. Here the value stays at
# the last stated balance until the next one.
#
# A contribution often posts some days before the stated balance includes it.
# Each one is moved to the stated day, within SETTLEMENT_DAYS, whose change it
# explains best, so neither day reads it as a gain or a loss. An entry somebody
# dates EARLY_DAYS late at most is moved back the same way.
#
# Everything is in the account's own currency.
class InvestmentStatement::StatedSeries
  # How long after its entry a contribution may take to reach the balance, and
  # how old a stated balance may be and still close the range.
  SETTLEMENT_DAYS = 10
  EARLY_DAYS = 3

  # arrived is value that came with the account, or left with it at its
  # cut-off; flow is net contributions. Both join the day at its start.
  Day = Data.define(:date, :open, :close, :arrived, :flow) do
    def gain
      close - open - arrived - flow
    end
  end

  # active_until is the last day the account counts, as
  # Portfolio::DailyReturns takes it.
  def initialize(account, date_range:, active_until: nil)
    @account = account
    @date_range = date_range
    @active_until = active_until&.to_date
  end

  # One Day for each day of date_range. Empty when the account has no balance
  # to open from by the end of it.
  def days
    @days ||= start ? build_days : []
  end

  private
    attr_reader :account, :date_range, :active_until

    # The last day of the range with a value of its own.
    def last_day
      @last_day ||= [ date_range.end, Date.current, active_until ].compact.min
    end

    # Balances after the range tell whether a contribution near its end had
    # already reached the balance by then.
    def horizon
      @horizon ||= [ last_day + SETTLEMENT_DAYS, Date.current, active_until ].compact.min
    end

    # The [date, value] the series opens from: the last stated day before the
    # range. An account first stated inside the range arrives that day, because
    # a linked account's earlier balances are only worked out backwards from
    # it. An account nobody stated a balance for opens from its own balances.
    def start
      return @start if defined?(@start)

      @start = if last_day >= date_range.begin && balances.any?
        before = stated_dates.select { |date| date < date_range.begin }.max
        first = before || stated_dates.find { |date| date <= last_day }
        first ||= [ balances.first.first, date_range.begin - 1 ].max

        [ first, balance_on(first) ] if first <= last_day
      end
    end

    def opened_before?
      start.first < date_range.begin
    end

    # [[date, end_balance], ...], oldest first.
    def balances
      @balances ||= account.balances
        .where(currency: account.currency, date: ..horizon)
        .order(:date)
        .pluck(:date, :end_balance)
    end

    def balance_on(date)
      index = balances.bsearch_index { |balance_date, _| balance_date > date } || balances.size
      index.zero? ? nil : balances[index - 1].last
    end

    # An opening anchor is left out: on a linked account it is where the
    # history was made to begin, not a balance somebody read.
    def stated_dates
      @stated_dates ||= begin
        valued = account.entries.joins("JOIN valuations ON valuations.id = entries.entryable_id")
          .where(entryable_type: "Valuation", date: ..horizon)
          .where.not(valuations: { kind: "opening_anchor" })
          .distinct.pluck(:date)
        listed = account.holdings.where(date: ..horizon).where.not(account_provider_id: nil).distinct.pluck(:date)

        (valued | listed).select { |date| date >= balances.first.first }.sort
      end
    end

    # { date => value } of the days after the start that state a value. The
    # range closes at its last balance when none was stated recently.
    def points
      @points ||= begin
        dates = stated_dates.select { |date| date > start.first }
        closing = (last_day - SETTLEMENT_DAYS)..last_day
        dates |= [ last_day ] if last_day > start.first && stated_dates.none? { |date| closing.cover?(date) }
        dates.sort.index_with { |date| balance_on(date) }
      end
    end

    # { date => net contribution } by the day the balance took it in. Matched
    # from some days before the start, so a contribution the opening balance
    # did not have yet is known by the time the range takes it in.
    def settled_flows
      previous = balance_on(matching_dates.first)
      unexplained = (matching_dates.drop(1) | points.keys).index_with do |date|
        value = balance_on(date)
        (value - previous).tap { previous = value }
      end

      entered_flows.each_with_object(Hash.new(0.to_d)) do |(date, amount), settled|
        near = unexplained.keys.select { |day| day.between?(date - EARLY_DAYS, date + SETTLEMENT_DAYS) }
        # After a gap the next stated day has it, however late that is.
        near |= [ unexplained.keys.find { |day| day >= date } ].compact
        day = near.min_by { |candidate| [ (unexplained[candidate] - amount).abs, (candidate - date).abs ] }
        next if day.nil? || pending?(date, amount, unexplained[day])

        unexplained[day] -= amount
        settled[day] += amount
      end
    end

    # A recent contribution that no balance shows yet. Counted now, it would
    # read as a loss until the balance catches up.
    def pending?(date, amount, change)
      horizon < date + SETTLEMENT_DAYS && (change - amount).abs > amount.abs / 2
    end

    # The stated days up to the start.
    def matching_dates
      return [ start.first ] unless opened_before?

      stated_dates.select { |date| date.between?(start.first - SETTLEMENT_DAYS, start.first) }.presence || [ start.first ]
    end

    def entered_flows
      InvestmentStatement::Totals
        .new(account.family, account_ids: [ account.id ], date_range: (matching_dates.first + 1)..horizon, currency: account.currency,
             cash_brokerage_ids: (account.cash_brokerage? ? [ account.id ] : []))
        .net_flows_by_date
        .sort
    end

    def build_days
      flows = settled_flows
      value = opened_before? ? start.last : 0.to_d

      date_range.map do |date|
        open = value
        arrived = 0.to_d

        if active_until && date > active_until
          arrived = -open
          value = 0.to_d
        elsif !opened_before? && date == start.first
          arrived = value = start.last
        else
          value = points.fetch(date, value)
        end

        Day.new(date: date, open: open, close: value, arrived: arrived, flow: date > last_day ? 0.to_d : flows.fetch(date, 0.to_d))
      end
    end
end
