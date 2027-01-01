# The days on which money from outside reached the core cash fund of an account
# whose provider lists holdings but no transactions. They are read from
# consecutive provider snapshots: a day counts when the value of the money
# market funds rose and no other position shrank, since a sale also pays into
# the core fund.
class SimplefinAccount::Investments::CashArrivals
  # The most a money market fund pays in a month, as part of its value. Its
  # dividend can land between the same two snapshots as the money.
  MONTHLY_DIVIDEND_RATE = 0.005.to_d

  # Keeps that allowance from hiding a small amount: a fund large enough pays
  # more in a month than some contributions are worth.
  DIVIDEND_SHARE_OF_AMOUNT = 0.01.to_d

  CENT = 0.01.to_d

  Arrival = Data.define(:date, :rise, :fund_value_before, :fund) do
    # True when the rise is this amount, or this amount and a dividend.
    def covers?(amount)
      dividend = [ fund_value_before * MONTHLY_DIVIDEND_RATE, amount * DIVIDEND_SHARE_OF_AMOUNT ].min

      (rise - amount).between?(-CENT, [ dividend, CENT ].max)
    end
  end

  def initialize(account, since:)
    @account = account
    @since = since
  end

  def call
    snapshots.each_cons(2).filter_map do |(_, before), (date, after)|
      next if date < since || position_shrank?(before, after)

      value_before = cash_value(before)
      rise = cash_value(after) - value_before
      next unless rise.positive?

      Arrival.new(date: date, rise: rise, fund_value_before: value_before, fund: cash_rows(after).max_by(&:amount).security.ticker)
    end
  end

  private
    attr_reader :account, :since

    # Only the provider's own rows: the rows calculated for the days in between
    # carry a later quantity back and would hide the day it changed.
    def snapshots
      rows = account.holdings.where.not(account_provider_id: nil).where(currency: account.currency)
      first_day = rows.where(date: ...since).maximum(:date) || since

      rows.where(date: first_day..).includes(:security).group_by(&:date).sort
    end

    def cash_rows(rows)
      rows.select do |row|
        SimplefinAccount::Investments::BalanceCalculator.cash_equivalent?(symbol: row.security.ticker, description: row.security.name)
      end
    end

    def cash_value(rows)
      cash_rows(rows).sum(0.to_d, &:amount)
    end

    def position_shrank?(before, after)
      quantities_after = after.to_h { |row| [ row.security_id, row.qty ] }

      (before - cash_rows(before)).any? { |row| quantities_after.fetch(row.security_id, 0) < row.qty }
    end
end
