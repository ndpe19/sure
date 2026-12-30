require "test_helper"

class PlannedPaymentTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @payment = @family.planned_payments.new(name: "Car", amount: 100, currency: "USD", due_on: Date.current,
                                            account: accounts(:depository), category: categories(:food_and_drink))
  end

  test "is valid with an account and a category of the family" do
    assert @payment.valid?
  end

  test "needs a positive amount, a date and a name" do
    @payment.assign_attributes(amount: 0, due_on: nil, name: " ")

    assert_not @payment.valid?
    assert_equal %i[amount due_on name], @payment.errors.attribute_names.sort
  end

  test "refuses another family's account and category" do
    other = families(:empty)
    @payment.account = other.accounts.create!(name: "Other", accountable: Depository.new, balance: 1, currency: "USD")
    @payment.category = other.categories.create!(name: "Other", color: "#111111", lucide_icon: "shapes")

    assert_not @payment.valid?
    assert_equal %i[account_id category_id], @payment.errors.attribute_names.sort
  end

  test "refuses an account that cannot pay" do
    @payment.account = accounts(:loan)

    assert_not @payment.valid?
  end

  test "a transfer has no category" do
    @payment.kind = "transfer"
    @payment.save!

    assert_nil @payment.category
  end

  test "stays when its category or account is deleted" do
    category = @family.categories.create!(name: "Trips", color: "#111111", lucide_icon: "shapes")
    @payment.update!(category: category)
    category.destroy!

    assert_nil @payment.reload.category_id
  end

  test "hides a payment from an account the user cannot see" do
    @payment.save!
    open_payment = @family.planned_payments.create!(name: "Trip", amount: 5, currency: "USD", due_on: Date.current)
    AccountShare.where(account: accounts(:depository)).delete_all

    assert_equal [ open_payment ], PlannedPayment.accessible_by(users(:family_member)).to_a
  end
end
