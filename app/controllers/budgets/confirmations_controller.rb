# The last step of the budget setup. The amounts are already saved, one by one,
# so this only repeats the month in the rest of its year when asked.
class Budgets::ConfirmationsController < ApplicationController
  include BudgetOwnership

  before_action :set_budget
  before_action :ensure_budget_editable!

  def create
    if params[:rest_of_year] == "1"
      changed = Budget::RestOfYear.new(@budget).apply_plan!
      flash[:notice] = t(".success", count: changed.size) if changed.any?
    end

    redirect_to budget_path(@budget, **budget_owner_query)
  end

  private
    def set_budget
      @budget = resolve_budget(Budget.param_to_date(params[:budget_month_year], family: Current.family))
      raise ActiveRecord::RecordNotFound unless @budget&.initialized?
    end
end
