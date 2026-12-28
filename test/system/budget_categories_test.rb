require "application_system_test_case"

class BudgetCategoriesTest < ApplicationSystemTestCase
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

  test "a group collapses, and its name opens the details without collapsing it" do
    visit budget_path(@budget)

    click_link "Food presentation"
    assert_selector "dialog[open] h3", text: "Food presentation"
    send_keys :escape
    assert_no_selector "dialog[open]"
    assert_text "Dining presentation"

    find("summary", text: "Food presentation").find("svg", match: :first).click
    assert_no_text "Dining presentation"
    assert_text "Food presentation"
  end

  private
    def add_line(name, budgeted:, parent: nil)
      category = @budget.family.categories.create!(name: name, color: "#4da568", parent: parent)
      @budget.budget_categories.create!(category: category, budgeted_spending: budgeted, currency: "USD")
    end
end
