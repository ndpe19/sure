require "application_system_test_case"

class BudgetCategoriesTest < ApplicationSystemTestCase
  include ActionView::RecordIdentifier
  include EntriesTestHelper

  setup do
    sign_in users(:family_admin)
    @budget = budgets(:one)

    @food = add_line("Food presentation", budgeted: 300)
    @dining = add_line("Dining presentation", budgeted: 50, parent: @food.category)
    @groceries = add_line("Groceries presentation", budgeted: 250, parent: @food.category)
    @fun = add_line("Fun presentation", budgeted: 100)
    create_transaction(category: @dining.category, amount: 80, date: Date.current)
  end

  test "the over-budget filter keeps whole groups and hides the others" do
    visit budget_path(@budget)
    assert_text "Fun presentation"

    click_button "Over Budget"

    assert_no_text "Fun presentation"
    assert_text "Food presentation"
    assert_text "Dining presentation"
    assert_text "Groceries presentation"

    visit current_url
    assert_text "Dining presentation"
    assert_no_text "Fun presentation"

    within("[role=group][aria-label='Filter budget categories']", match: :first) { click_button "All" }
    assert_text "Fun presentation"
  end

  test "a category opens its page, where a bar lists the transactions of its month" do
    last_month = @budget.start_date - 1.month
    create_transaction(category: @dining.category, name: "Older dinner", amount: 35, date: last_month)

    visit budget_path(@budget)
    click_link "Food presentation"

    assert_selector "h1", text: "Food presentation"
    assert_selector "h2", text: I18n.l(@budget.start_date, format: :month_year)
    assert_no_text "Older dinner"

    find("a[aria-label='#{I18n.l(last_month, format: :month_year)}: $35.00']").click
    assert_selector "h2", text: I18n.l(last_month, format: :month_year)
    assert_text "Older dinner"

    click_link "Yearly"
    assert_selector "h2", exact_text: last_month.year.to_s
    assert_text "Older dinner"
  end

  test "a group collapses" do
    visit budget_path(@budget)
    assert_text "Dining presentation"

    find("summary", text: "Food presentation").find("svg", match: :first).click
    assert_no_text "Dining presentation"
    assert_text "Food presentation"
  end

  test "a click on the budget amount changes it, for the later months too" do
    next_month = @budget.family.budgets.create!(start_date: @budget.start_date.next_month, end_date: @budget.start_date.next_month.end_of_month, currency: "USD", budgeted_spending: 0)
    next_month.sync_budget_categories
    visit budget_path(@budget)

    find("button[aria-label='Change the budget of Dining presentation ($50)']").click
    assert_field "Dining presentation · #{@budget.name}", with: "50.00", focused: true
    # The amount is selected, so typing replaces it.
    send_keys "95"
    click_button "Save"

    assert_text "Budget of Dining presentation changed for this month and 1 later month"
    assert_selector "button[aria-label='Change the budget of Dining presentation ($95)']"
    assert_no_button "Save"
    assert_equal 95, next_month.budget_categories.find_by!(category: @dining.category).budgeted_spending
  end

  test "a click inside the form of a parent does not collapse its group" do
    pets = add_line("Pets presentation", budgeted: 80)
    vet = add_line("Vet presentation", budgeted: 0, parent: pets.category)
    create_transaction(category: vet.category, amount: 10, date: Date.current)
    create_transaction(category: vet.category, amount: 10, date: Date.current.prev_month)
    visit budget_path(@budget)

    find("button[aria-label='Change the budget of Pets presentation ($80)']").click
    find("h3", text: "Spending history").click

    assert_text "Vet presentation"
    assert_button "Save"
  end

  test "a change of an amount leaves collapsed groups collapsed" do
    visit budget_path(@budget)
    find("summary", text: "Food presentation").find("svg", match: :first).click
    assert_no_text "Dining presentation"

    find("button[aria-label='Change the budget of Fun presentation ($100)']").click
    assert_field "Fun presentation · #{@budget.name}", focused: true
    send_keys "120", :enter

    assert_selector "button[aria-label='Change the budget of Fun presentation ($120)']"
    assert_no_text "Dining presentation"
  end

  test "the setup repeats an amount typed just before the confirmation in the rest of the year" do
    october = Budget.find_or_bootstrap(@budget.family, start_date: Date.new(Date.current.year + 1, 10, 1))
    october.update!(budgeted_spending: 500, expected_income: 900)
    visit budget_budget_categories_path(october)

    check "Apply to the rest of #{october.start_date.year}"
    fill_in dom_id(october.budget_categories.find_by!(category: @fun.category), :budgeted_spending), with: "120"
    click_button "Confirm"

    assert_text "Budget applied to this month and 2 later months"
    3.times do |months|
      budget = @budget.family.budgets.find_by!(start_date: october.start_date + months.months)
      assert_equal 120, budget.budget_categories.find_by!(category: @fun.category).budgeted_spending
    end
  end

  private
    def add_line(name, budgeted:, parent: nil)
      category = @budget.family.categories.create!(name: name, color: "#4da568", parent: parent)
      @budget.budget_categories.create!(category: category, budgeted_spending: budgeted, currency: "USD")
    end
end
