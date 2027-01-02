# Running spending total of this year, up to today, beside the whole of last
# year: the "This year vs last year" choice of the dashboard's spending widget.
#
# Days come from IncomeStatement#net_daily_expense_series, so the totals agree
# with Reports for the same dates and a refund lowers the line.
#
# The two years line up by calendar date, not by day number: March 1 shares a
# position with March 1 whether or not either year has a February 29. To leave
# room for that day, positions are those of a leap year (1 to 366), and a year
# without it has no point at position 60.
class IncomeStatement::YearOverYearSpending
  AXIS_DAYS = 366
  AXIS_YEAR = 2000 # any leap year

  Point = Data.define(:position, :date, :total)

  class << self
    # Where a date sits on the shared axis.
    def position(date)
      Date.new(AXIS_YEAR, date.month, date.day).yday
    end

    # The first day of each month as [ position, date ], for the axis labels.
    def month_starts
      (1..12).map { |month| Date.new(AXIS_YEAR, month, 1) }.map { |date| [ date.yday, date ] }
    end
  end

  attr_reader :current_period, :previous_period

  def initialize(income_statement, as_of: Date.current)
    @income_statement = income_statement
    @current_period = Period.custom(start_date: as_of.beginning_of_year, end_date: as_of)
    last_year = as_of.prev_year
    @previous_period = Period.custom(start_date: last_year.beginning_of_year, end_date: last_year.end_of_year)
    # On February 29 this is February 28.
    @comparison_date = last_year
  end

  # The last day of last year that the headline figure counts.
  attr_reader :comparison_date

  def periods
    [ current_period, previous_period ]
  end

  # One point per day, days without spending included. `category_ids` is the
  # filter of IncomeStatement#net_daily_expense_series.
  def current_series(category_ids: nil)
    running_totals(current_period, category_ids)
  end

  def previous_series(category_ids: nil)
    running_totals(previous_period, category_ids)
  end

  # Last year's spending up to the same date as today.
  def previous_total_to_date(category_ids: nil)
    previous_series(category_ids: category_ids).find { |point| point.date == comparison_date }.total
  end

  private
    attr_reader :income_statement

    def running_totals(period, category_ids)
      (@running_totals ||= {})[[ period.start_date, category_ids ]] ||= begin
        daily = income_statement.net_daily_expense_series(period: period, category_ids: category_ids)
                                .to_h { |day| [ day.date, day.total.to_d ] }
        sum = 0.to_d
        period.date_range.map do |date|
          sum += daily.fetch(date, 0)
          Point.new(position: self.class.position(date), date: date, total: sum)
        end
      end
    end
end
