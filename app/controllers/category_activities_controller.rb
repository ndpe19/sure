# The page of one category: its bars over time, and the transactions, budget
# and summary of the selected bar.
class CategoryActivitiesController < ApplicationController
  include BudgetOwnership

  before_action :set_category

  def show
    @activity = Category::Activity.new(
      @category,
      family: Current.family,
      income_statement: Current.family.income_statement(
        accounts: Budget.reporting_accounts_for(Current.family, owner_id: budget_owner&.id)
      ),
      interval: params[:interval],
      date: date_param(:date),
      last_date: date_param(:last_date)
    )
    @budget_line = budget_line
    @breadcrumbs = plan_breadcrumb_prefix + [
      [ t("breadcrumbs.budgets"), budgets_overview_path ],
      [ @category.display_name, nil ]
    ]

    load_transactions
  end

  private
    def set_category
      @category = if params[:category_id] == Category::Activity::UNCATEGORIZED_PARAM
        Category.uncategorized
      else
        Current.family.categories.find(params[:category_id])
      end
    end

    def date_param(key)
      Date.iso8601(params[key].to_s)
    rescue Date::Error
      nil
    end

    # Whose budget the page belongs to; nil for the household budget.
    def budget_owner
      return unless Current.family.personal_budgets?
      return if viewing_household_budget? && Current.family.household_budget_enabled?

      budget_target_user
    end

    # The month's budget for the category. Only read: looking at an old bar
    # must not create a budget for its month.
    def budget_line
      return if @activity.interval != "monthly" || @activity.income?

      period = @activity.selected_period
      budget = Current.family.budgets.find_by(start_date: period.start_date, end_date: period.end_date, user: budget_owner)
      return unless budget&.initialized?

      Budget::RolloverCalculator.new(family: Current.family, user: budget_owner).recompute!
      budget.current_user = Current.user
      line = if @category.id
        budget.budget_categories.find { |budget_category| budget_category.category_id == @category.id }
      else
        budget.uncategorized_budget_category
      end
      line && Budget::CategoryOverview::Line.new(line)
    end

    def budgets_overview_path
      date = @activity.anchor_date
      return budgets_path unless Budget.budget_date_valid?(date, family: Current.family)

      month_start, _ = Budget.period_for(date, family: Current.family)
      budget_path(Budget.date_to_param(month_start), **budget_owner_query)
    end

    def load_transactions
      @pagy, @transactions = pagy(
        @activity.transactions.joins(:entry).merge(Entry.reverse_chronological).includes(
          { entry: :account }, :category, :merchant, :tags,
          { transfer_as_outflow: { inflow_transaction: { entry: :account } } },
          { transfer_as_inflow: { inflow_transaction: { entry: :account }, outflow_transaction: [ :category, { entry: :account } ] } }
        ),
        limit: safe_per_page(50)
      )
      Transaction::ActivitySecurityPreloader.new(@transactions).preload

      # Each part of a split on its own row: only the parts in this category count.
      @split_parents = {}
      @split_parent_entry_ids = Entry.split_parent_ids_among(@transactions.map { |transaction| transaction.entry.id })
      @projected_recurring = []
    end
end
