# What one category cost (or earned) day by day, week by week, and so on: the
# bars of the category page and the transactions behind the selected bar.
#
# The bars and the list read the same rows, IncomeStatement#category_outflows,
# so they always agree with each other and with the budget and Reports. A refund
# lowers its category, and a parent includes its subcategories.
class Category::Activity
  UNCATEGORIZED_PARAM = "uncategorized"

  # How many bars each interval shows at once.
  BARS = { "daily" => 31, "weekly" => 26, "monthly" => 30, "quarterly" => 20, "yearly" => 10 }.freeze
  INTERVALS = BARS.keys.freeze
  DEFAULT_INTERVAL = "monthly"

  Bar = Data.define(:period, :total, :selected)

  class << self
    # The bar of an interval that holds the date. Months follow the family's
    # budget months, which can start on another day than the first.
    def period_for(interval, date, family:)
      start_date, end_date =
        case interval
        when "daily"     then [ date, date ]
        when "weekly"    then [ date.beginning_of_week, date.end_of_week ]
        when "monthly"   then Budget.period_for(date, family: family)
        when "quarterly" then [ date.beginning_of_quarter, date.end_of_quarter ]
        when "yearly"    then [ date.beginning_of_year, date.end_of_year ]
        end

      Period.custom(start_date: start_date, end_date: end_date)
    end

    # The interval with a bar for exactly these dates, or nil.
    def interval_for(start_date, end_date, family:)
      range = start_date.to_date..end_date.to_date
      INTERVALS.find { |interval| period_for(interval, range.begin, family: family).date_range == range }
    end
  end

  attr_reader :category, :interval, :selected_period

  # `date` is any day of the selected bar. `last_date` is any day of the last
  # bar to show; without it the chart ends today, or where the selection needs.
  def initialize(category, family:, income_statement:, interval: nil, date: nil, last_date: nil)
    @category = category
    @family = family
    @income_statement = income_statement
    @interval = INTERVALS.include?(interval) ? interval : DEFAULT_INTERVAL
    @selected_period = period_for(within_reach(date || Date.current))
    @last_date = last_date && within_reach(last_date)
  end

  def bars
    @bars ||= periods.map do |period|
      Bar.new(period: period, total: total_in(period), selected: period.start_date == selected_period.start_date)
    end
  end

  # The same side Reports puts the category on, decided from its whole history.
  def income?
    return false if category.id.nil?

    @income_statement.refund_netting.side(category.parent_id || category.id, "expense") == "income"
  end

  # The usual amount per bar, over the bars shown that are complete. nil when
  # there are too few of them to call anything usual.
  def average
    complete = bars.select { |bar| bar.period.end_date < Date.current && first_activity && bar.period.start_date >= first_activity }
    complete.sum(&:total) / complete.size if complete.many?
  end

  def axis
    @axis ||= Axis.new([ *bars.map(&:total), average ].compact)
  end

  # Days to end the chart on for the arrows, or nil at either end.
  def earlier_last_date
    first_start = periods.first.start_date
    shift(last_period, -page_size).start_date if first_activity && first_start > first_activity
  end

  def later_last_date
    return if last_period.start_date >= newest_period.start_date

    [ shift(last_period, page_size).start_date, newest_period.start_date ].min
  end

  def last_date
    last_period.start_date
  end

  # The day that keeps the selection when the interval changes: the latest one
  # of the selected bar that is not in the future.
  def anchor_date
    [ selected_period.end_date, [ Date.current, selected_period.start_date ].max ].min
  end

  # --- The selected bar ---

  def transactions
    @income_statement.reportable_transactions(period: selected_period).where(category_id: category_ids)
  end

  def total
    total_in(selected_period)
  end

  def transactions_count
    selected_outflows.size
  end

  # Of the transactions that could be converted to the family currency, which
  # are the ones in `total`.
  def average_transaction
    total / selected_amounts.size if selected_amounts.any?
  end

  def largest_transaction
    selected_amounts.max
  end

  def first_transaction_date
    selected_outflows.map(&:date).min
  end

  def last_transaction_date
    selected_outflows.map(&:date).max
  end

  private
    # A typed-in year far away would make a period or a chart without end.
    def within_reach(date)
      date.clamp(Date.new(1970, 1, 1), 10.years.from_now.to_date)
    end

    def period_for(date)
      self.class.period_for(interval, date, family: @family)
    end

    def shift(period, count)
      start = period.start_date
      period_for(
        case interval
        when "daily"     then start + count.days
        when "weekly"    then start + count.weeks
        when "monthly"   then start + count.months
        when "quarterly" then start + (count * 3).months
        when "yearly"    then start + count.years
        end
      )
    end

    # An arrow moves half a chart, so some of the bars stay in view.
    def page_size
      BARS.fetch(interval) / 2
    end

    # The chart never goes past today, except for a selection in the future.
    def newest_period
      @newest_period ||= [ period_for(Date.current), selected_period ].max_by(&:start_date)
    end

    def last_period
      @last_period ||= if @last_date
        [ period_for(@last_date), newest_period ].min_by(&:start_date)
      elsif selected_period.start_date < shift(newest_period, 1 - BARS.fetch(interval)).start_date
        [ shift(selected_period, page_size), newest_period ].min_by(&:start_date)
      else
        newest_period
      end
    end

    # Oldest first. Bars before the category's first transaction are always
    # empty, so they are left out, except for a selected one.
    def periods
      @periods ||= begin
        all = (1 - BARS.fetch(interval)..0).map { |count| shift(last_period, count) }
        oldest = [ first_activity || Date.current, selected_period.start_date ].min
        all.select { |period| period.end_date >= oldest }.presence || [ last_period ]
      end
    end

    def first_activity
      @first_activity ||= @family.transactions.where(category_id: category_ids).joins(:entry).minimum("entries.date")
    end

    def category_ids
      @category_ids ||= category.id ? [ category.id, *@family.categories.where(parent_id: category.id).pluck(:id) ] : [ nil ]
    end

    def outflows
      @outflows ||= begin
        shown = [ *periods, selected_period ]
        @income_statement.category_outflows(
          period: Period.custom(start_date: shown.map(&:start_date).min, end_date: shown.map(&:end_date).max),
          category_ids: category_ids
        )
      end
    end

    def totals_by_date
      @totals_by_date ||= outflows.group_by(&:date).transform_values { |rows| rows.sum { |row| signed(row.amount || 0) } }
    end

    def total_in(period)
      totals_by_date.sum(0.to_d) { |date, total| period.date_range.cover?(date) ? total : 0 }
    end

    def selected_outflows
      @selected_outflows ||= outflows.select { |row| selected_period.date_range.cover?(row.date) }
    end

    def selected_amounts
      @selected_amounts ||= selected_outflows.filter_map { |row| row.amount && signed(row.amount) }
    end

    def signed(amount)
      income? ? -amount : amount
    end
end
