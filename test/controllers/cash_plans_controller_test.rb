require "test_helper"

class CashPlansControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    sign_in @user
    ensure_tailwind_build
  end

  test "turns away a user without preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    get cash_plan_url

    assert_redirected_to root_path
  end

  test "shows the plan without payments" do
    get cash_plan_url

    assert_response :success
    assert_select "p", text: I18n.t("cash_plans.payments.empty_title")
  end

  test "lists each payment with what pays for it, and those not counted" do
    category = categories(:food_and_drink)
    counted = plan_payment("Party", Date.current + 40, category: category)
    past = plan_payment("Old", Date.current - 3)
    later = plan_payment("Far", Date.current + 3.years)

    get cash_plan_url

    assert_select "##{dom_id(counted)}", text: /#{I18n.t("cash_plans.payment.not_covered")}/
    assert_select "##{dom_id(past)}", text: /#{I18n.t("cash_plans.payments.past")}/
    assert_select "##{dom_id(later)}", text: /#{I18n.t("cash_plans.payments.later")}/
  end

  test "saves the minimum and warns below it" do
    patch cash_plan_url, params: { cash_plan: { minimum: "9000000" } }
    assert_redirected_to cash_plan_path

    get cash_plan_url
    assert_match(/Your minimum is \$9,000,000/, response.body)
  end

  test "refuses a minimum that is not an amount" do
    [ "-1", "abc", "" ].each do |value|
      patch cash_plan_url, params: { cash_plan: { minimum: value } }
      assert_response :unprocessable_entity
    end
    assert_equal 0, @user.reload.cash_plan_minimum
  end

  test "the Plan page shows the next payments" do
    plan_payment("New roof", Date.current + 10)

    get plan_url

    assert_select "#cash-plan-card", text: /New roof/
  end

  private
    def plan_payment(name, date, **attributes)
      @user.family.planned_payments.create!(name: name, amount: 100, currency: "USD", due_on: date, **attributes)
    end
end
