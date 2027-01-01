require "test_helper"

class CategoryActivitiesControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper

  setup do
    travel_to Time.zone.local(2026, 12, 15, 12)
    sign_in @user = users(:family_admin)
    ensure_tailwind_build
    @family = @user.family
    @category = @family.categories.create!(name: "Food page", color: "#4da568")
    create_transaction(name: "November shop", amount: 20, date: Date.new(2026, 11, 20), category: @category)
    create_transaction(name: "December shop", amount: 30, date: Date.new(2026, 12, 3), category: @category)
  end

  test "a bar leads to the transactions of its period only" do
    get category_activity_url(@category)

    assert_response :success
    assert_select "h2", text: "December 2026"
    assert_match "December shop", response.body
    assert_no_match "November shop", response.body

    get css_select("a[aria-label='November 2026: $20.00']").sole["href"]

    assert_select "h2", text: "November 2026"
    assert_select "a[aria-current='true'][aria-label='November 2026: $20.00']", count: 1
    assert_match "November shop", response.body
    assert_no_match "December shop", response.body
  end

  test "every interval has its own bars and keeps the selection" do
    titles = { "Daily" => "December 15, 2026", "Weekly" => "Dec 14, 2026 – Dec 20, 2026", "Quarterly" => "Q4 2026", "Yearly" => "2026" }

    titles.each do |label, title|
      get category_activity_url(@category)
      get css_select("[role=group] a").find { |link| link.text == label }["href"]

      assert_response :success
      assert_select "h2", text: title
    end

    assert_match "November shop", response.body
    assert_match "December shop", response.body
  end

  test "shows the month's budget with an amount that can be changed" do
    budget = Budget.find_or_bootstrap(@family, start_date: Date.new(2026, 12, 1), user: @user)
    budget.update!(budgeted_spending: 500, expected_income: 1000)
    line = budget.budget_categories.find_by!(category: @category)
    line.update!(budgeted_spending: 100)

    get category_activity_url(@category)

    assert_select "[data-ds--popover-frame-src-value=?]", edit_budget_budget_category_amount_path(budget, line)
    assert_select "dd", text: /\$70/
    assert_select "a[href=?][data-turbo-frame=drawer]", budget_budget_category_path(budget, line)

    get category_activity_url(@category, interval: "yearly")
    assert_select "h3", text: /Budget/, count: 0
  end

  test "looking at a month does not create its budget" do
    assert_no_difference -> { Budget.count } do
      get category_activity_url(@category, date: "2026-11-01")
    end

    assert_response :success
  end

  test "shows uncategorized transactions" do
    create_transaction(name: "Loose shop", amount: 5, date: Date.new(2026, 12, 4))

    get category_activity_url("uncategorized")

    assert_response :success
    assert_match "Loose shop", response.body
    assert_no_match "December shop", response.body
  end

  test "unreadable parameters fall back to this month" do
    get category_activity_url(@category, interval: "hourly", date: "nonsense", last_date: "9999-99-99")

    assert_response :success
    assert_select "h2", text: "December 2026"
  end

  test "another family's category is not found" do
    get category_activity_url(families(:empty).categories.create!(name: "Foreign", color: "#4da568"))

    assert_response :not_found
  end

  test "counts only the accounts that the viewer can see" do
    account = @family.accounts.create!(name: "Private", owner: @user, balance: 0, currency: "USD", accountable: Depository.new)
    create_transaction(account: account, name: "Private shop", amount: 70, date: Date.new(2026, 12, 5), category: @category)
    get category_activity_url(@category)
    assert_match "Private shop", response.body

    sign_in users(:family_member)
    get category_activity_url(@category)

    assert_response :success
    assert_no_match "Private shop", response.body
  end

  test "a personal budget's page counts the owner's accounts only" do
    @family.update!(personal_budgets: true)
    mine = @family.accounts.create!(name: "Mine", owner: @user, balance: 0, currency: "USD", accountable: Depository.new)
    other = @family.accounts.create!(name: "Other", owner: users(:family_member), balance: 0, currency: "USD", accountable: Depository.new)
    other.share_with!(@user, permission: "read_only") if other.respond_to?(:share_with!)
    create_transaction(account: mine, name: "My shop", amount: 1, date: Date.new(2026, 12, 5), category: @category)
    create_transaction(account: other, name: "Other shop", amount: 2, date: Date.new(2026, 12, 5), category: @category)

    get category_activity_url(@category)
    assert_match "My shop", response.body
    assert_no_match "Other shop", response.body

    get category_activity_url(@category, owner: "household")
    assert_match "Other shop", response.body
  end
end
