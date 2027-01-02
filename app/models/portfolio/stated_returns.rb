# Portfolio::DailyReturns, with the accounts whose balances do not follow from
# their entries (InvestmentStatement::LedgerReturn) read from the balances that
# were stated for them (InvestmentStatement::StatedSeries). Every other account
# is read as DailyReturns reads it.
#
# The two parts are separate scopes, so a transfer between them leaves one and
# enters the other, and the day's sum nets it out.
class Portfolio::StatedReturns < Portfolio::DailyReturns
  SUMMED = %i[value_open value_close external_flow composition_flow income fees market revaluations fx_effect].freeze
  FLAGS = %i[rate_missing unvalued_journal contribution_rate_missing contribution_journal_unpriced].freeze

  def rows
    @rows ||= stated_account_ids.empty? ? super : merged_rows
  end

  private
    def stated_account_ids
      @stated_account_ids ||= InvestmentStatement::LedgerReturn
        .new(nil, account_ids: account_ids, date_range: period.date_range)
        .account_ids
    end

    def merged_rows
      parts = stated_accounts.map { |account| stated_rows(account) }
      others = account_ids - stated_account_ids
      parts << entry_rows(others) if others.any?

      parts.transpose.map { |day_rows| merge(day_rows) }
    end

    def stated_accounts
      Account.where(id: stated_account_ids).includes(:family).order(:id)
    end

    def entry_rows(ids)
      Portfolio::DailyReturns.new(
        account_ids: ids, currency: currency, period: period, active_until_dates: active_until_dates.slice(*ids)
      ).rows
    end

    # Income and fees are still what the entries say; the market is whatever
    # else moved the stated value.
    def stated_rows(account)
      active_until = active_until_dates[account.id]&.to_date
      days = InvestmentStatement::StatedSeries
        .new(account, date_range: period.date_range, active_until: active_until)
        .days.index_by(&:date)
      rates = rates_by_date(account.currency)
      close = nil

      entry_rows([ account.id ]).map do |entry_row|
        day = days[entry_row.date]
        rate, previous_rate = rates.call(entry_row.date), rates.call(entry_row.date - 1)
        open = close || (day ? day.open * previous_rate.to_d : 0.to_d)
        close = day ? day.close * rate.to_d : 0.to_d
        flow = day ? day.flow * previous_rate.to_d : 0.to_d
        arrived = day ? day.arrived * previous_rate.to_d : 0.to_d
        gain = day ? day.gain * previous_rate.to_d : 0.to_d

        entry_row.with(
          value_open: open,
          value_close: close,
          external_flow: flow,
          composition_flow: arrived,
          market: gain - entry_row.income + entry_row.fees,
          revaluations: 0.to_d,
          fx_effect: day ? day.close * (rate.to_d - previous_rate.to_d) : 0.to_d,
          unvalued_journal: false,
          contribution_journal_unpriced: false
        )
      end
    end

    def merge(day_rows)
      sums = SUMMED.index_with { |name| day_rows.sum(0.to_d, &name) }
      flags = FLAGS.index_with { |name| day_rows.any?(&name) }
      capital = sums.values_at(:value_open, :external_flow, :composition_flow).sum

      Row.new(date: day_rows.first.date, **sums, **flags, suppressed: !capital.positive? || flags[:unvalued_journal])
    end

    # The last rate by a date, else the first one after it, as #rate_lookup
    # reads it for the other accounts; nil when the pair has none. The entry
    # rows already report that as rate_missing.
    def rates_by_date(from)
      return ->(_date) { 1.to_d } if from == currency

      rates = ExchangeRate.where(from_currency: from, to_currency: currency).order(:date).pluck(:date, :rate)
      lambda do |date|
        index = rates.bsearch_index { |rate_date, _| rate_date > date } || rates.size
        rates[[ index - 1, 0 ].max]&.last
      end
    end
end
