# Sets what a category may spend in its month and, when asked, in every later
# month that already has a budget. A month without one needs nothing: its budget
# starts as a copy of the latest one.
class BudgetCategory::AmountChange
  attr_reader :later_budgets

  def initialize(budget_category, amount:, future_months: false)
    @budget = budget_category.budget
    @category = budget_category.category
    @amount = [ amount.to_d, 0 ].max
    @later_budgets = future_months ? @budget.later_budgets.to_a : []
  end

  # The carry is recomputed after the commit, never inside it. The calculator
  # takes an advisory lock, and taking it while these rows are locked can
  # deadlock (see BudgetCategory.move_allocation!).
  def save!
    Budget.transaction do
      [ @budget, *later_budgets ].each { |budget| apply_to(budget) }
    end

    Budget::RolloverCalculator.new(family: @budget.family, user: @budget.user).recompute!
  end

  private
    def apply_to(budget)
      budget.reallocate! do
        line = line_in(budget)
        line.update_budgeted_spending!([ @amount, subcategory_budgets(line) ].max)
      end
    end

    # A category created after the month was opened has no line there yet.
    def line_in(budget)
      budget.budget_categories.find_by(category: @category) || begin
        budget.sync_budget_categories
        budget.budget_categories.find_by!(category: @category)
      end
    end

    # A parent without subcategory budgets in this month can have some in a
    # later one, and never holds less than they add up to.
    def subcategory_budgets(line)
      line.subcategories.sum { |subcategory| subcategory[:budgeted_spending] || 0 }
    end
end
