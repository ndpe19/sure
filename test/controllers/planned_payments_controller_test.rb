require "test_helper"

class PlannedPaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @payment = @user.family.planned_payments.create!(name: "Car", amount: 100, currency: "USD", due_on: Date.current + 30)
    sign_in @user
    ensure_tailwind_build
  end

  test "turns away a user without preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    assert_no_difference "PlannedPayment.count" do
      post planned_payments_url, params: { planned_payment: { name: "Trip", amount: 5, due_on: Date.current } }
    end
    assert_redirected_to root_path
  end

  test "adds a payment" do
    get new_planned_payment_url
    assert_response :success

    assert_difference "PlannedPayment.count" do
      post planned_payments_url, params: { planned_payment: {
        name: "Tax", amount: "1200.50", due_on: "2027-04-15", kind: "expense",
        category_id: categories(:food_and_drink).id, account_id: accounts(:depository).id
      } }
    end

    assert_redirected_to cash_plan_path
    payment = @user.family.planned_payments.find_by!(name: "Tax")
    assert_equal [ BigDecimal("1200.5"), "USD", categories(:food_and_drink) ], [ payment.amount, payment.currency, payment.category ]
  end

  test "shows what is wrong with a payment" do
    assert_no_difference "PlannedPayment.count" do
      post planned_payments_url, params: { planned_payment: { name: "", amount: "0", due_on: "" } }
    end
    assert_response :unprocessable_entity
  end

  test "changes and deletes a payment" do
    get edit_planned_payment_url(@payment)
    assert_response :success

    patch planned_payment_url(@payment), params: { planned_payment: { amount: "250" } }
    assert_redirected_to cash_plan_path
    assert_equal 250, @payment.reload.amount

    delete planned_payment_url(@payment)
    assert_redirected_to cash_plan_path
    assert_not PlannedPayment.exists?(@payment.id)
  end

  test "another family's payment and account are not found" do
    other = families(:empty)
    foreign = other.planned_payments.create!(name: "Other", amount: 1, currency: "USD", due_on: Date.current)
    account = other.accounts.create!(name: "Other", accountable: Depository.new, balance: 1, currency: "USD")

    delete planned_payment_url(foreign)
    assert PlannedPayment.exists?(foreign.id)

    patch planned_payment_url(@payment), params: { planned_payment: { account_id: account.id } }
    assert_nil @payment.reload.account_id
  end
end
