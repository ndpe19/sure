require "test_helper"

class Budgets::ConfirmationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:family_admin)
    @family = families(:dylan_family)
    @october = Date.new(Date.current.year + 1, 10, 1)
    @budget = Budget.find_or_bootstrap(@family, start_date: @october)
    @budget.update!(budgeted_spending: 400, expected_income: 900)
    @line = @budget.budget_categories.find_by!(category: categories(:food_and_drink))
    @line.update!(budgeted_spending: 150)
  end

  test "opens the budget and changes no other month without the choice" do
    assert_no_difference "Budget.count" do
      post budget_confirmation_path(@budget)
    end

    assert_redirected_to budget_path(@budget)
    assert_nil flash[:notice]
  end

  test "repeats the budget in the rest of the year" do
    assert_difference -> { @family.budgets.count }, 2 do
      post budget_confirmation_path(@budget), params: { rest_of_year: "1" }
    end

    assert_redirected_to budget_path(@budget)
    assert_equal "Budget applied to this month and 2 later months", flash[:notice]
    december = @family.budgets.find_by!(start_date: @october + 2.months)
    assert_equal 400, december.budgeted_spending
    assert_equal 150, december.budget_categories.find_by!(category: @line.category).budgeted_spending
  end

  test "a month without a budget cannot be confirmed" do
    @budget.update!(budgeted_spending: nil)

    post budget_confirmation_path(@budget), params: { rest_of_year: "1" }

    assert_response :not_found
  end

  test "a read-only viewer cannot confirm another member's budget" do
    owner = users(:family_member)
    @family.update!(personal_budgets: true)
    budget = Budget.find_or_bootstrap(@family, start_date: @october, user: owner)
    budget.update!(budgeted_spending: 100)
    BudgetShare.create!(owner: owner, viewer: users(:family_admin), permission: "read_only")

    assert_no_difference "Budget.count" do
      post budget_confirmation_path(budget, owner: owner.id), params: { rest_of_year: "1" }
    end

    assert_response :not_found
  end
end
