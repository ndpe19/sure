module CategoryActivitiesHelper
  # The category page with another interval, selection or chart position.
  def category_activity_view_path(activity, **params)
    category_activity_path(
      activity.category.id || Category::Activity::UNCATEGORIZED_PARAM,
      interval: activity.interval,
      **budget_owner_query,
      **params
    )
  end

  def category_activity_period_title(interval, period)
    start_date, end_date = period.start_date, period.end_date

    case interval
    when "daily"     then l(start_date, format: :long)
    when "monthly"   then start_date.day == 1 ? l(start_date, format: :month_year) : category_activity_date_range(period)
    when "quarterly" then t("category_activities.show.quarter_year", quarter: (start_date.month / 3.0).ceil, year: start_date.year)
    when "yearly"    then start_date.year.to_s
    else category_activity_date_range(period)
    end
  end

  # Short, because the year or month above the bars completes it.
  def category_activity_bar_label(interval, period)
    case interval
    when "daily"     then period.start_date.day.to_s
    when "weekly"    then l(period.start_date, format: :short)
    when "monthly"   then l(period.start_date, format: "%b")
    when "quarterly" then t("category_activities.show.quarter", quarter: (period.start_date.month / 3.0).ceil)
    when "yearly"    then period.start_date.year.to_s
    end
  end

  # What bars are grouped under: months for days, years for the rest.
  def category_activity_group_label(interval, period)
    case interval
    when "daily"  then l(period.start_date, format: :short_month_year)
    when "yearly" then nil
    else period.start_date.year.to_s
    end
  end

  # A bar hangs below zero when refunds were more than the spending.
  def category_activity_bar_style(bar, axis, color)
    zero = axis.position(0)
    top = axis.position(bar.total)

    "bottom: #{[ zero, top ].min}%; height: #{(top - zero).abs.round(2)}%; background-color: #{color}"
  end

  private
    def category_activity_date_range(period)
      t("category_activities.show.range",
        start_date: l(period.start_date, format: :short_with_year),
        end_date: l(period.end_date, format: :short_with_year))
    end
end
