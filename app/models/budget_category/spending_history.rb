# What a category cost in the months before its budget, to set an amount by.
class BudgetCategory::SpendingHistory
  MONTHS = 6

  Month = Data.define(:start_date, :spending)

  def initialize(budget_category)
    @budget_category = budget_category
    @budget = budget_category.budget
    @family = @budget.family
  end

  # Oldest first. A budget for a later month looks back from the current month,
  # because the ones between have no spending yet. Months before the family's
  # first transaction are left out, or they would pull the average down.
  def months
    @months ||= periods.map do |period|
      Month.new(start_date: period.start_date, spending: @budget.budget_category_spending_in(period, @budget_category))
    end
  end

  def last_month
    months.last
  end

  def average
    months.sum(&:spending) / months.size
  end

  def highest
    months.map(&:spending).max
  end

  private
    def periods
      first_activity = @family.earliest_activity_date
      return [] unless first_activity

      MONTHS.downto(1)
        .map { |ago| Period.custom(**period_dates(latest_start - ago.months)) }
        .select { |period| period.end_date >= first_activity }
    end

    def latest_start
      [ @budget.start_date, period_dates(Date.current)[:start_date] ].min
    end

    def period_dates(date)
      start_date, end_date = Budget.period_for(date, family: @family)
      { start_date: start_date, end_date: end_date }
    end
end
