require "test_helper"

class BudgetsHelperTest < ActionView::TestCase
  test "budget figures are whole units" do
    assert_equal "$437", format_budget_figure(436.5, "USD")
    assert_equal "-$1,700", format_budget_figure(-1700.2, "USD")
    assert_equal "$0", format_budget_figure(0, "USD")
  end

  test "a figure below one unit keeps its decimals so it never reads as zero" do
    assert_equal "-$0.40", format_budget_figure(-0.4, "USD")
    assert_equal "$0.05", format_budget_figure(0.05, "USD")
  end

  test "the remaining tone follows the sign" do
    assert_equal :success, budget_remaining_tone(1.to_d)
    assert_equal :neutral, budget_remaining_tone(0.to_d)
    assert_equal :error, budget_remaining_tone(-1.to_d)
  end
end
