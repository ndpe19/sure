# Repeats a month's budget in the later months of its calendar year. A month
# that was never opened, or has no budget yet, gets one.
class Budget::RestOfYear
  def initialize(budget)
    @budget = budget
  end

  def year
    @budget.start_date.year
  end

  def start_dates
    @start_dates ||= (1..11)
      .map { |months| @budget.start_date >> months }
      .select { |date| date.year == year && Budget.budget_date_valid?(date, family: @budget.family) }
  end

  # Only the planned spending and income. A month that already has a budget
  # keeps its category amounts.
  def apply_totals!
    apply { |month| month.initialized? ? month.copy_totals_from(@budget) : month.copy_plan_from(@budget) }
  end

  # The whole month: totals, category amounts and rollover choices.
  def apply_plan!
    apply { |month| month.copy_plan_from(@budget) }
  end

  private
    # The carry is recomputed after the commit, never inside it (see
    # BudgetCategory.move_allocation!).
    def apply
      changed = Budget.transaction do
        months = start_dates.map { |date| month_starting(date) }
        # Amounts in another currency cannot be repeated as they are.
        months.select { |month| month.currency == @budget.currency }.each { |month| yield month }
      end

      Budget::RolloverCalculator.new(family: @budget.family, user: @budget.user).recompute!
      changed
    end

    def month_starting(date)
      start_date, end_date = Budget.period_for(date, family: @budget.family)
      month = @budget.family.budgets.find_or_create_by!(start_date: start_date, end_date: end_date, user: @budget.user) do |budget|
        budget.currency = @budget.family.currency
      end
      month.sync_budget_categories
      month
    end
end
