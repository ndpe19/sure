# Changes one category's amount from the budget page.
class BudgetCategories::AmountsController < ApplicationController
  include BudgetOwnership

  before_action :set_budget
  before_action :ensure_budget_editable!
  before_action :set_budget_category

  def edit
    @history = BudgetCategory::SpendingHistory.new(@budget_category)
    @later_budgets_count = @budget.later_budgets.count
  end

  def update
    change = BudgetCategory::AmountChange.new(@budget_category, **amount_params)
    change.save!

    flash[:notice] = success_message(change.later_budgets.size)
    respond_to do |format|
      # Every figure on the page can change, so it reloads in place. Without a
      # request id, or the browser would ignore it as an echo of its own request.
      format.turbo_stream { render turbo_stream: turbo_stream.refresh(request_id: nil) }
      format.html { redirect_to budget_path(@budget, **budget_owner_query) }
    end
  end

  private
    def set_budget
      @budget = resolve_budget(Budget.param_to_date(params[:budget_month_year], family: Current.family))
      raise ActiveRecord::RecordNotFound unless @budget&.initialized?
    end

    def set_budget_category
      @budget_category = @budget.budget_categories.find(params[:budget_category_id])
      raise ActiveRecord::RecordNotFound unless @budget_category.own_amount?
    end

    def amount_params
      permitted = params.require(:budget_category).permit(:budgeted_spending, :future_months)

      { amount: permitted[:budgeted_spending], future_months: permitted[:future_months] == "1" }
    end

    def success_message(later_months)
      name = @budget_category.category.display_name
      return t(".success", category: name) if later_months.zero?

      t(".success_with_later_months", category: name, count: later_months)
    end
end
