require "test_helper"

class PlansControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    ensure_tailwind_build
  end


  # The status pill beside this bar was already amber for a depleted reserve
  # while the bar itself stayed neutral: the same goal reported as needing
  # attention and not, an inch apart.
  #
  # Counted rather than matched: a fixture goal is already off its pace, so
  # the markup is on the page either way and a presence check passes without
  # the fix.
  test "the goals card bars a depleted reserve in warning colour" do
    bar = /h-full bg-warning rounded-full/

    get plan_url
    before = response.body.scan(bar).size

    family = @user.family
    account = Account.create!(family: family, accountable: Depository.new,
                              name: "Reserve pot", currency: family.currency, balance: 1_000)
    family.goals.create!(name: "Precaution", target_amount: 6_000,
                         currency: family.currency, kind: "maintained") do |g|
      g.goal_accounts.build(account: account, allocated_amount: 1_000)
    end

    get plan_url

    assert_response :success
    assert_equal before + 1, response.body.scan(bar).size,
                 "the depleted reserve's bar stayed neutral"
  end

  # The budget pill follows the same near-limit rule as each budget line.
  test "the budget card keeps a budget filled by bills out of the near-limit state" do
    assert_equal I18n.t("reports.budget_performance.status.good"), budget_pill(bills_paid: 950)
  end

  test "the budget card marks a budget near its limit by spending outside bills" do
    assert_equal I18n.t("reports.budget_performance.status.warning"), budget_pill(bills_paid: 0)
  end

  test "goals missing an exchange rate share one warning line" do
    2.times do |i|
      account = @user.family.accounts.create!(name: "Euro reserve #{i}", accountable: Depository.new,
                                             currency: "EUR", balance: 100)
      @user.family.goals.create!(name: "Trip #{i}", target_amount: 1_000, currency: "USD") do |g|
        g.goal_accounts.build(account: account)
      end
    end
    ExchangeRate.stubs(:provider).returns(nil)

    get plan_url

    assert_response :success
    assert_equal 1, response.body.scan(I18n.t("plans.goals_card.currency_warning", count: 2, currencies: "EUR")).size
  end

  test "the goals card shows the months an emergency fund covers and what a dated goal needs" do
    family = @user.family
    family.goals.destroy_all
    IncomeStatement.any_instance.stubs(:median_expense).returns(BigDecimal("5000"))
    Goal::MonthlyTotal.any_instance.stubs(average_left_money: Money.new(1_000, "USD"), months_averaged: 12)
    fund = Account.create!(family: family, accountable: Depository.new, name: "Fund", currency: "USD", balance: 22_000)
    family.goals.create!(name: "Emergency", currency: "USD", kind: "maintained", target_mode: "months_of_expenses", target_months: 6) do |g|
      g.goal_accounts.build(account: fund)
    end
    car = Account.create!(family: family, accountable: Depository.new, name: "Car", currency: "USD", balance: 0)
    family.goals.create!(name: "Car", currency: "USD", target_amount: 12_000, target_date: 300.days.from_now.to_date) do |g|
      g.goal_accounts.build(account: car)
    end

    get plan_url

    assert_response :success
    assert_match I18n.t("plans.goals_card.covers_part", months: "4.4", count: 6), response.body
    assert_match I18n.t("plans.goals_card.needs_monthly", amount: "$1,200"), response.body
    assert_equal [ "$1,200", "$1,000", "$200" ], css_select("[data-goals-monthly-total] dd").map { |dd| dd.text.strip }
    assert_match I18n.t("plans.goals_monthly_total.short"), response.body
  end

  test "the goals card has no monthly total without a dated goal" do
    @user.family.goals.where.not(target_date: nil).destroy_all

    get plan_url

    assert_response :success
    assert_select "[data-goals-monthly-total]", count: 0
  end

  test "redirects users without preview access to budgets" do
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => false))

    get plan_url

    assert_redirected_to budgets_path
  end

  test "renders budget and goals summary cards with drill-in links" do
    get plan_url

    assert_response :success
    assert_match I18n.t("plans.budget_card.title"), response.body
    assert_match I18n.t("plans.goals_card.title"), response.body
    assert_select "a[href=?]", budget_path(Budget.date_to_param(Date.current))
    assert_select "a[href=?]", goals_path
  end

  test "lists active goals with links to their detail pages" do
    get plan_url

    assert_response :success
    goal = goals(:vacation_italy)
    assert_match goal.name, response.body
    assert_select "a[href=?]", goal_path(goal)
  end

  test "shows the goals empty state when the family has no goals" do
    @user.family.goals.destroy_all

    get plan_url

    assert_response :success
    assert_match I18n.t("goals.empty_state.body"), response.body
    assert_select "a[href=?]", goals_path, count: 0
  end

  test "keeps the all-goals link when only completed or archived goals remain" do
    @user.family.goals.each { |goal| goal.update_columns(state: "archived") }

    get plan_url

    assert_response :success
    assert_match I18n.t("goals.empty_state.body"), response.body
    assert_select "a[href=?]", goals_path, minimum: 1
  end

  test "shows the budget setup CTA when the month is uninitialized" do
    budgets(:one).update!(budgeted_spending: nil)

    get plan_url

    assert_response :success
    assert_match I18n.t("plans.budget_card.empty_body"), response.body
    assert_select "a[href=?]", edit_budget_path(Budget.date_to_param(Date.current))
  end

  private
    # The budget card's status pill for a 1,000 budget with 950 spent.
    def budget_pill(bills_paid:)
      budgets(:one).update!(budgeted_spending: 1_000)
      Budget.any_instance.stubs(:actual_spending).returns(950)
      Budget.any_instance.stubs(:bills_paid).returns(bills_paid)

      get plan_url

      assert_response :success
      labels = %w[good warning over].map { |status| I18n.t("reports.budget_performance.status.#{status}") }
      css_select("span[title]").map { |span| span["title"] }.find { |title| labels.include?(title) }
    end
end

class PlansControllerHouseholdSwitchingTest < ActionDispatch::IntegrationTest
  setup do
    @family = families(:empty)
    @family.update!(personal_budgets: true)
    @owner = users(:josh)
    @owner.update!(preferences: (@owner.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @owner
    ensure_tailwind_build
  end

  test "renders a household/mine switcher once personal_budgets is on, and switches to household" do
    get plan_url

    assert_response :success
    assert_select "a[href=?]", plan_path(owner: "household")
    assert_select "a[href=?]", plan_path(owner: @owner.id)

    get plan_url, params: { owner: "household" }
    assert_response :success
  end

  test "hides the household pill when household_budget_enabled is off" do
    @family.update!(household_budget_enabled: false)

    get plan_url

    assert_response :success
    assert_select "a[href=?]", plan_path(owner: "household"), count: 0
  end
end
