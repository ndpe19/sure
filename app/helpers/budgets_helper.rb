module BudgetsHelper
  # Forwards the current `owner` param (if any) so links generated while
  # viewing the household budget or a shared member's budget keep pointing
  # at that same budget instead of silently resetting to "mine". Defined
  # here (rather than only in BudgetOwnership) so it's available to any view
  # context, including isolated view tests that render budget partials
  # without a full BudgetsController/BudgetCategoriesController/
  # PlansController request cycle.
  def budget_owner_query
    params[:owner].present? ? { owner: params[:owner] } : {}
  end

  # The category's page, open on the budget's month.
  def budget_category_activity_path(budget_category)
    category_activity_path(
      budget_category.category.id || Category::Activity::UNCATEGORIZED_PARAM,
      date: budget_category.budget.start_date,
      **budget_owner_query
    )
  end

  # Whole units, because the category list is scanned and not reconciled; the
  # category page has the exact amounts. An amount below one unit keeps its decimals,
  # or money that is left (or overspent) would read as zero.
  def format_budget_figure(amount, currency)
    money = Money.new(amount, currency)

    amount.nonzero? && amount.abs < 1 ? money.format : money.format(precision: 0)
  end

  def budget_remaining_tone(amount)
    return :neutral if amount.zero?

    amount.negative? ? :error : :success
  end
end
