require "test_helper"

class BudgetCategories::AmountsControllerTest < ActionDispatch::IntegrationTest
  include ActionView::RecordIdentifier
  include EntriesTestHelper

  setup do
    sign_in users(:family_admin)
    @budget = budgets(:one)
    @food = add_line("Food amounts", budgeted: 500)
    @groceries = add_line("Groceries amounts", budgeted: 500, parent: @food.category)
  end

  test "edit shows the amount and the spending of the six months before" do
    create_transaction(category: @groceries.category, amount: 60, date: @budget.start_date - 6.months)
    create_transaction(category: @groceries.category, amount: 360, date: @budget.start_date - 1.day)

    get edit_budget_budget_category_amount_path(@budget, @groceries)

    assert_response :success
    assert_select "turbo-frame##{dom_id(@groceries, :amount)} form[action=?]", budget_budget_category_amount_path(@budget, @groceries) do
      assert_select "input.privacy-sensitive.privacy-sensitive-interactive[name='budget_category[budgeted_spending]'][value='500.00']"
      assert_select "p", text: "Last month (#{I18n.l(@budget.start_date - 1.month, format: "%b")})"
      assert_select "p", text: "$70"
      assert_select "li", count: 6
      assert_select "li:first-child", text: /\$60/
      assert_select "li:last-child", text: /\$360/
    end
  end

  test "edit offers the later months only when there are some" do
    get edit_budget_budget_category_amount_path(@budget, @groceries)
    assert_select "input[type=checkbox]", count: 0

    2.times { |index| add_later_budget(index + 1) }

    get edit_budget_budget_category_amount_path(@budget, @groceries)
    assert_select "input[type=checkbox][name='budget_category[future_months]'][checked]", count: 1
    assert_select "label", text: /Changes 2 later months that have a budget/
  end

  test "update changes the month and refreshes the page in place" do
    later = add_later_budget(1)

    patch budget_budget_category_amount_path(@budget, @groceries),
          params: { budget_category: { budgeted_spending: "650" } },
          as: :turbo_stream

    assert_response :success
    # A refresh that names this request would be ignored by the browser that sent it.
    assert_select "turbo-stream[action=refresh]:not([request-id])", count: 1
    assert_equal "Budget of Groceries amounts changed", flash[:notice]
    assert_equal 650, @groceries.reload.budgeted_spending
    assert_equal 650, @food.reload.budgeted_spending
    assert_equal 0, later.budget_categories.find_by!(category: @groceries.category).budgeted_spending
  end

  test "update changes the later months when asked" do
    later = add_later_budget(1)

    patch budget_budget_category_amount_path(@budget, @groceries),
          params: { budget_category: { budgeted_spending: "650", future_months: "1" } }

    assert_redirected_to budget_path(@budget)
    assert_equal "Budget of Groceries amounts changed for this month and 1 later month", flash[:notice]
    assert_equal 650, @groceries.reload.budgeted_spending
    assert_equal 650, later.budget_categories.find_by!(category: @groceries.category).budgeted_spending
  end

  test "a parent that adds up its subcategories cannot be changed" do
    get edit_budget_budget_category_amount_path(@budget, @food)
    assert_response :not_found

    patch budget_budget_category_amount_path(@budget, @food), params: { budget_category: { budgeted_spending: "1" } }
    assert_response :not_found
    assert_equal 500, @food.reload.budgeted_spending
  end

  test "a month without a budget has no amount to change" do
    @budget.update!(budgeted_spending: nil)

    get edit_budget_budget_category_amount_path(@budget, @groceries)

    assert_response :not_found
  end

  private
    def add_line(name, budgeted:, parent: nil)
      category = @budget.family.categories.create!(name: name, color: "#4da568", parent: parent)
      @budget.budget_categories.create!(category: category, budgeted_spending: budgeted, currency: "USD")
    end

    def add_later_budget(months)
      month = @budget.start_date + months.months
      @budget.family.budgets.create!(start_date: month, end_date: month.end_of_month, currency: "USD", budgeted_spending: 0)
             .tap(&:sync_budget_categories)
    end
end

class BudgetCategories::AmountsControllerSharingTest < ActionDispatch::IntegrationTest
  setup do
    @family = families(:empty)
    @family.update!(personal_budgets: true)
    @owner = users(:josh)
    @viewer = users(:ann)
    @family.categories.create!(name: "Groceries", color: "#6172F3")
    @budget = Budget.find_or_bootstrap(@family, start_date: Date.current, user: @owner)
    @budget.update!(budgeted_spending: 100)
    @line = @budget.budget_categories.first
    sign_in @viewer
  end

  test "a read_write viewer changes the owner's budget and stays on it" do
    BudgetShare.create!(owner: @owner, viewer: @viewer, permission: "read_write")

    get edit_budget_budget_category_amount_path(@budget, @line, owner: @owner.id)
    assert_response :success
    assert_select "form[action=?]", budget_budget_category_amount_path(@budget, @line, owner: @owner.id)

    patch budget_budget_category_amount_path(@budget, @line, owner: @owner.id), params: { budget_category: { budgeted_spending: "80" } }
    assert_redirected_to budget_path(@budget, owner: @owner.id)
    assert_equal 80, @line.reload.budgeted_spending
  end

  test "a read_only viewer cannot open or change an amount" do
    BudgetShare.create!(owner: @owner, viewer: @viewer, permission: "read_only")

    get edit_budget_budget_category_amount_path(@budget, @line, owner: @owner.id)
    assert_response :not_found

    patch budget_budget_category_amount_path(@budget, @line, owner: @owner.id), params: { budget_category: { budgeted_spending: "80" } }
    assert_response :not_found
    assert_equal 0, @line.reload.budgeted_spending
  end

  test "a member without a share cannot reach the owner's amounts" do
    patch budget_budget_category_amount_path(@budget, @line, owner: @owner.id), params: { budget_category: { budgeted_spending: "80" } }

    assert_response :not_found
    assert_equal 0, @line.reload.budgeted_spending
  end
end
