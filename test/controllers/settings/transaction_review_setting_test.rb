require "test_helper"

# The family setting that turns the review inbox on (Transaction::Reviewable).
class Settings::TransactionReviewSettingTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @admin = users(:family_admin)
  end

  # Unlike the preview features in the same section, the inbox needs no
  # preview access.
  test "an admin sees the toggle without preview access" do
    get settings_preferences_url

    assert_response :success
    assert_select "input[name='user[family_attributes][transaction_review]']"
    assert_match I18n.t("settings.preferences.show.transaction_review"), response.body
  end

  test "a member does not see the toggle" do
    sign_in users(:family_member)

    get settings_preferences_url

    assert_response :success
    assert_select "input[name='user[family_attributes][transaction_review]']", count: 0
  end

  test "an admin can turn the review inbox on and off" do
    patch user_url(@admin), params: {
      user: { redirect_to: "preferences", family_attributes: { id: @admin.family.id, transaction_review: "1" } }
    }

    assert_redirected_to settings_preferences_url
    assert @admin.family.reload.transaction_review?

    patch user_url(@admin), params: {
      user: { redirect_to: "preferences", family_attributes: { id: @admin.family.id, transaction_review: "0" } }
    }

    assert_not @admin.family.reload.transaction_review?
  end

  test "a member cannot turn the review inbox on" do
    sign_in member = users(:family_member)

    patch user_url(member), params: {
      user: { redirect_to: "preferences", family_attributes: { id: member.family.id, transaction_review: "1" } }
    }

    assert_redirected_to settings_profile_url
    assert_not member.family.reload.transaction_review?
  end
end
