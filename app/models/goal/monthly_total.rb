# One monthly amount for every goal with a target date, next to what its user
# usually has left to save in a month.
#
# Whole currency units throughout, rounded goal by goal, so the total is the sum
# of the amounts printed for each goal and the difference is that of the two
# figures above it.
class Goal::MonthlyTotal
  # Income and spending come from the retirement plan, saved or not: its user's
  # accounts, medians over the last 12 whole months, and contributions to
  # investment accounts left out of the spending. Counted there, money that
  # feeds an investment goal would be taken off twice.
  def initialize(goals, retirement_plan:, as_of:)
    @goals = goals
    @retirement_plan = retirement_plan
    @as_of = as_of
  end

  def any?
    needs.any?
  end

  def goals_count
    needs.size
  end

  def needed_money
    Money.new(needs.sum, currency)
  end

  # Nil without tracked income: spending alone does not say what is left.
  def usually_left_money
    return @usually_left_money if defined?(@usually_left_money)

    income = @retirement_plan.annual_income(@as_of)
    @usually_left_money = if income.positive?
      Money.new(((income - @retirement_plan.annual_expenses(@as_of)) / 12).round, currency)
    end
  end

  # Negative when the goals ask for more than is usually left.
  def difference_money
    usually_left_money && usually_left_money - needed_money
  end

  private
    # A goal whose currency has no rate yet drops out of the total and its
    # count; Goal#convert_money records it for the card's missing-rate warning.
    def needs
      @needs ||= @goals.filter_map do |goal|
        need = goal.monthly_need_money
        next if need.nil?

        amount = goal.convert_money(need, to: currency).amount.round
        amount if amount.positive?
      end
    end

    def currency
      @retirement_plan.user.family.primary_currency_code
    end
end
