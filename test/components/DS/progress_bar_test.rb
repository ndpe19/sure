require "test_helper"

class DS::ProgressBarTest < ViewComponent::TestCase
  test "fills the clamped percent" do
    render_inline(DS::ProgressBar.new(percent: 42.34))
    assert_selector "div > div[style='inline-size: 42.3%']"

    render_inline(DS::ProgressBar.new(percent: 140))
    assert_selector "div > div[style='inline-size: 100.0%']"

    render_inline(DS::ProgressBar.new(percent: -5))
    assert_selector "div > div[style='inline-size: 0.0%']"
  end

  test "hairline is thin and faint" do
    render_inline(DS::ProgressBar.new(percent: 10, tone: :success, size: :hairline))
    assert_selector "div.h-0\\.5 > div.bg-success\\/50"

    render_inline(DS::ProgressBar.new(percent: 10, tone: :success))
    assert_selector "div.h-1\\.5 > div.bg-success"
  end

  test "unknown tone falls back to neutral" do
    render_inline(DS::ProgressBar.new(percent: 10, tone: :bogus))
    assert_selector "div > div.bg-inverse"
  end

  test "is a progressbar only when labelled" do
    render_inline(DS::ProgressBar.new(percent: 30, label: "Budget used"))
    assert_selector "[role='progressbar'][aria-valuenow='30'][aria-label='Budget used']"

    render_inline(DS::ProgressBar.new(percent: 30))
    assert_no_selector "[role='progressbar']"
    assert_selector "[aria-hidden='true']"
  end

  test "forwards class and data to the track" do
    render_inline(DS::ProgressBar.new(percent: 30, class: "mt-2", data: { testid: "bar" }))
    assert_selector "div.mt-2.rounded-full[data-testid='bar'] > div"
  end
end
