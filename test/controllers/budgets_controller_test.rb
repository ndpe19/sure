require "test_helper"

class BudgetsControllerTest < ActionDispatch::IntegrationTest
  include ActionView::RecordIdentifier
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    sign_in @user
    ensure_tailwind_build
  end

  test "index redirects to the current month budget" do
    get budgets_url

    assert_redirected_to budget_path(Budget.date_to_param(Date.current))
  end

  test "show renders the budget page" do
    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
  end

  test "show renders when the budget has spending but no expected income" do
    budgets(:one).update!(budgeted_spending: 4000, expected_income: nil)

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
  end

  test "show reconciles parent overage without marking shared children over budget" do
    budget = budgets(:one)
    parent_category = Category.create!(
      name: "Vehicle budget presentation",
      family: budget.family,
      color: "#4da568",
      lucide_icon: "car"
    )
    limited_category = Category.create!(
      name: "Vehicle payment presentation",
      parent: parent_category,
      family: budget.family
    )
    shared_category = Category.create!(
      name: "Vehicle fuel presentation",
      parent: parent_category,
      family: budget.family
    )
    parent_budget_category = BudgetCategory.create!(
      budget: budget,
      category: parent_category,
      budgeted_spending: 100,
      currency: "USD"
    )
    BudgetCategory.create!(
      budget: budget,
      category: limited_category,
      budgeted_spending: 80,
      currency: "USD"
    )
    shared_budget_category = BudgetCategory.create!(
      budget: budget,
      category: shared_category,
      budgeted_spending: 0,
      currency: "USD"
    )

    Entry.create!(
      account: accounts(:depository),
      entryable: Transaction.create!(category: limited_category),
      date: Date.current,
      name: "Vehicle payment expense",
      amount: 1,
      currency: "USD"
    )
    Entry.create!(
      account: accounts(:depository),
      entryable: Transaction.create!(category: parent_category),
      date: Date.current,
      name: "Vehicle parent expense",
      amount: 190.90,
      currency: "USD"
    )

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    parent_group = group_with(budget, parent_budget_category)
    assert_select parent_group, "> summary", text: /-\$92/
    assert_select parent_group, "> summary .bg-destructive", count: 1
    # The shared child has no spending, so it waits behind "Show 1 unused category".
    assert_select parent_group, "details a[href=?]", category_activity_path(shared_budget_category.category, date: budget.start_date), count: 1
    assert_select parent_group, "details summary", text: "Show 1 unused category"
  end

  test "show keeps an over-budget subcategory inside its on-track parent" do
    budget = budgets(:one)
    parent = add_budget_line(budget, "Food presentation", budgeted: 300)
    child = add_budget_line(budget, "Dining presentation", budgeted: 50, parent: parent.category)
    create_transaction(category: child.category, amount: 80, date: Date.current)

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    group = group_with(budget, parent)
    assert_select group, "> summary", text: /1 over/
    assert_select group, "> summary .bg-success", count: 1
    assert_select group, "##{dom_id(child)}", text: /-\$30/
    assert_nil group["data-budget-filter-target"], "the over-budget filter keeps the whole group"
  end

  test "show lists categories marked as fixed in their own section on top" do
    budget = budgets(:one)
    fixed = add_budget_line(budget, "Housing presentation", budgeted: 300, fixed_expense: true)
    flexible = add_budget_line(budget, "Fun presentation", budgeted: 500)

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    sections = css_select("section").select { |section| section.at_css("h3") }
    assert_equal %w[Fixed Flexible], sections.map { |section| section.at_css("h3").text.strip }
    assert_select sections.first, "a[href=?]", category_activity_path(fixed.category, date: budget.start_date), count: 1
    assert_select sections.last, "a[href=?]", category_activity_path(flexible.category, date: budget.start_date), count: 1
  end

  test "show lists every category with its usual spending when the month has no budget" do
    budget = budgets(:one)
    parent = add_budget_line(budget, "Unplanned presentation")
    child = add_budget_line(budget, "Unplanned child presentation", parent: parent.category)
    budget.update!(budgeted_spending: nil)

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "[data-controller='budget-filter']", count: 0
    [ parent, child ].each do |line|
      assert_select "a[href=?]", category_activity_path(line.category, date: budget.start_date), text: /avg/
    end
  end

  test "show counts a child's carry in the parent's remainder and names it on the child" do
    budget = budgets(:one)
    parent_category = budget.family.categories.create!(name: "Parent rollover card", color: "#4da568")
    child_category = budget.family.categories.create!(name: "Child rollover card", parent: parent_category)
    previous_budget = budget.family.budgets.create!(
      start_date: 6.months.ago.beginning_of_month.to_date,
      end_date: 6.months.ago.end_of_month.to_date,
      budgeted_spending: 20,
      expected_income: 100,
      currency: "USD"
    )
    previous_budget.budget_categories.create!(
      category: parent_category, budgeted_spending: 20, currency: "USD"
    )
    previous_budget.budget_categories.create!(
      category: child_category, budgeted_spending: 20, currency: "USD", rollover_enabled: true
    )
    parent_budget_category = budget.budget_categories.create!(
      category: parent_category, budgeted_spending: 100, currency: "USD"
    )
    child_budget_category = budget.budget_categories.create!(
      category: child_category, budgeted_spending: 100, currency: "USD", rollover_enabled: true
    )

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select group_with(budget, parent_budget_category), "> summary", text: /\$120/
    assert_select "##{dom_id(child_budget_category)}", text: /\+\$20 from last month/
  end

  test "breadcrumbs include the Plan hub for preview users" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", plan_path, minimum: 1
  end

  test "renders no Plan links without preview features" do
    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    assert_select "a[href=?]", plan_path, count: 0
    assert_select "a[href=?]", budgets_path, minimum: 1
  end
  # --- Lot A3: cash on hand ---

  test "the cash panel is hidden without preview access" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => false))

    get budget_url(Budget.date_to_param(Date.current.beginning_of_month))

    assert_response :success
    assert_no_match I18n.t("budgets.available_cash.heading"), response.body
  end

  test "the cash panel shows what goals have already claimed" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))

    get budget_url(Budget.date_to_param(Date.current.beginning_of_month))

    assert_response :success
    assert_match I18n.t("budgets.available_cash.heading"), response.body
    assert_match I18n.t("budgets.available_cash.free"), response.body
  end

  test "the free figure is the cash panel's one hero figure" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    start_date = Date.current.beginning_of_month
    budget = Budget.find_or_bootstrap(@user.family, start_date: start_date, user: @user)

    get budget_url(Budget.date_to_param(start_date))

    assert_response :success
    free_row = css_select("dt").find { |dt| dt.text.strip == I18n.t("budgets.available_cash.free") }.parent
    assert_select free_row, "dd.privacy-sensitive", text: /#{Regexp.escape(budget.free_cash_money.format)}/
    assert_select free_row.parent, "dd.text-2xl", count: 1
    assert_select free_row, "dd.text-2xl", count: 1
  end

  test "show opens the amount form only for a category with an amount of its own" do
    budget = budgets(:one)
    parent = add_budget_line(budget, "Food presentation", budgeted: 300)
    child = add_budget_line(budget, "Dining presentation", budgeted: 300, parent: parent.category)
    sharing_child = add_budget_line(budget, "Snacks presentation", parent: parent.category)
    undivided_parent = add_budget_line(budget, "Fun presentation", budgeted: 80)
    create_transaction(amount: 25, date: Date.current)

    get budget_url(Budget.date_to_param(Date.current))

    assert_response :success
    [ child, sharing_child, undivided_parent ].each do |line|
      assert_select "[data-ds--popover-frame-src-value=?]", edit_budget_budget_category_amount_path(budget, line), count: 1
    end
    assert_select "[data-ds--popover-frame-src-value=?]", edit_budget_budget_category_amount_path(budget, parent), count: 0
    assert_select "button[aria-label=?]", "Change the budget of Dining presentation ($300)", count: 1
    assert_select "button[aria-label=?]", "Change the budget of Snacks presentation (shared)", count: 1
    assert_select "button[aria-label^=?]", "Change the budget of Uncategorized", count: 0
  end

  test "update changes only its own month by default" do
    october = Date.new(Date.current.year + 1, 10, 1)
    budget = Budget.find_or_bootstrap(@user.family, start_date: october)

    assert_no_difference "Budget.count" do
      patch budget_path(budget), params: { budget: { budgeted_spending: 700, expected_income: 1000 } }
    end

    assert_redirected_to budget_budget_categories_path(budget)
    assert_equal 700, budget.reload.budgeted_spending
  end

  test "update sets the totals of the rest of the year and keeps the choice for the categories" do
    october = Date.new(Date.current.year + 1, 10, 1)
    budget = Budget.find_or_bootstrap(@user.family, start_date: october)

    patch budget_path(budget), params: { budget: { budgeted_spending: 700, expected_income: 1000 }, rest_of_year: "1" }

    assert_redirected_to budget_budget_categories_path(budget, rest_of_year: 1)
    later = @user.family.budgets.where(start_date: [ october + 1.month, october + 2.months ])
    assert_equal [ [ 700, 1000 ] ] * 2, later.map { |month| [ month.budgeted_spending, month.expected_income ] }

    follow_redirect!
    assert_select "input[type=checkbox][name=rest_of_year][checked][form=?]", dom_id(budget, :confirm_form), count: 1
    assert_select "form##{dom_id(budget, :confirm_form)}[action=?]", budget_confirmation_path(budget), count: 1
  end

  test "the setup offers the rest of the year, but not in its last month" do
    year = Date.current.year + 1

    get edit_budget_path("nov-#{year}")
    assert_select "label", text: /Apply to the rest of #{year}\s+Also sets both amounts in 1 later month/
    assert_select "input[type=checkbox][name=rest_of_year][checked]", count: 0

    get edit_budget_path("dec-#{year}")
    assert_response :success
    assert_select "input[name=rest_of_year]", count: 0
  end

  private
    def add_budget_line(budget, name, budgeted: 0, **attributes)
      category = budget.family.categories.create!(name: name, color: "#4da568", **attributes)
      budget.budget_categories.create!(category: category, budgeted_spending: budgeted, currency: "USD")
    end

    # The card of a parent line: its summary holds the parent, its body the children.
    def group_with(budget, budget_category)
      path = category_activity_path(budget_category.category, date: budget.start_date)
      css_select("details").find { |details| details.at_css("> summary a[href='#{path}']") }
    end
end

class BudgetsControllerSharingTest < ActionDispatch::IntegrationTest
  setup do
    @family = families(:empty)
    @family.update!(personal_budgets: true)
    @owner = users(:josh)
    @viewer = users(:ann)
    @date = Date.current.beginning_of_month
  end

  test "household budget is viewable and editable by any family member" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner, household: true)
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: "household" })
    assert_response :success

    patch budget_url(Budget.date_to_param(@date), params: { owner: "household" }),
          params: { budget: { budgeted_spending: 1000, expected_income: 2000 } }
    assert_response :redirect
  end

  test "household tab is unreachable once household_budget_enabled is off, falling back to the viewer's own budget" do
    @family.update!(household_budget_enabled: false)
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: "household" })

    assert_response :success
    assert_equal @viewer.id, Budget.find_by(family: @family, start_date: @date).user_id
  end

  test "a member without a BudgetShare cannot view another member's personal budget" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner)
    sign_in @viewer

    get budget_url(Budget.date_to_param(@date), params: { owner: @owner.id })

    # Falls back to the viewer's own budget rather than the owner's.
    assert_response :success
    assert Budget.exists?(family: @family, start_date: @date, user_id: @viewer.id)
  end

  test "a read_only BudgetShare lets the viewer see but not edit the owner's budget" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner)
    BudgetShare.create!(owner: @owner, viewer: @viewer, permission: "read_only")
    sign_in @viewer

    @family.categories.create!(name: "Groceries", color: "#6172F3")
    Budget.find_by!(family: @family, user: @owner).update!(budgeted_spending: 100)

    get budget_url(Budget.date_to_param(@date), params: { owner: @owner.id })
    assert_response :success
    assert_select "button[aria-label^='Change the budget']", count: 0

    get edit_budget_url(Budget.date_to_param(@date), params: { owner: @owner.id })
    assert_response :not_found

    patch budget_url(Budget.date_to_param(@date), params: { owner: @owner.id }),
          params: { budget: { budgeted_spending: 1000, expected_income: 2000 } }
    assert_response :not_found
  end

  test "a read_write BudgetShare lets the viewer edit the owner's budget" do
    Budget.find_or_bootstrap(@family, start_date: @date, user: @owner)
    BudgetShare.create!(owner: @owner, viewer: @viewer, permission: "read_write")
    sign_in @viewer

    patch budget_url(Budget.date_to_param(@date), params: { owner: @owner.id }),
          params: { budget: { budgeted_spending: 1000, expected_income: 2000 } }

    assert_redirected_to budget_budget_categories_url(Budget.date_to_param(@date), owner: @owner.id)
    assert_equal 1000, Budget.find_by(family: @family, user: @owner).budgeted_spending.to_i
  end
end
