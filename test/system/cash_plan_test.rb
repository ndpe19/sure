require "application_system_test_case"

class CashPlanTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true), show_ai_sidebar: false)
    sign_in @user
  end

  test "a user adds a planned payment and sees it on the plan" do
    visit cash_plan_path
    click_link I18n.t("cash_plans.show.add"), match: :first

    within("dialog") do
      fill_in "planned_payment[name]", with: "New roof"
      fill_in "planned_payment[amount]", with: "800"
      find("input[name='planned_payment[due_on]']").set(Date.current + 45)
      click_button I18n.t("planned_payments.form.save")
    end

    assert_no_selector "dialog[open]"
    assert_text "New roof"
    assert_text I18n.t("cash_plans.payment.not_covered")
  end

  test "a user sets the forecast's income" do
    visit cash_plan_path
    click_link I18n.t("cash_plans.overview.settings")

    within("dialog") do
      assert_no_field "cash_plan[income_percentage]"
      select I18n.t("cash_plans.edit.income_bases.percentage"), from: "cash_plan[income_basis]"
      fill_in "cash_plan[income_percentage]", with: "80"
      assert_no_field "cash_plan[income_amount]"
      click_button I18n.t("cash_plans.edit.save")
    end

    assert_selector "[data-cash-plan-income]", text: "80% of your budgeted income"
  end
end
