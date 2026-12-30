# What one category does to the cash, month by month: its usual spending, and the
# budget money that waits in the account for a planned payment.
#
# A category's own part only: a parent's budget and history come without those of
# the subcategories that have a budget of their own.
class CashPlan::CategoryLine
  attr_reader :category, :average, :median, :available

  # `budgets` and `rollovers` hold one value for each month of the plan,
  # `history` the spending of past months, `payment_months` the indexes of the
  # months in which a planned payment uses this category. `carried` is what
  # earlier months rolled over into the current one.
  def initialize(category:, budgets:, rollovers:, history:, bills_monthly:, carried:, spent:, payment_months:)
    @category = category
    @budgets = budgets
    @rollovers = rollovers
    @average = history.any? ? history.sum / history.size : 0.to_d
    @median = median_of(history)
    @bills_monthly = bills_monthly
    @spent = spent
    @payment_months = payment_months
    @available = carried
  end

  def budget(index)
    @budgets[index]
  end

  # The cautious figure: the budget, or what the category costs in an average
  # month if that is more. Bills count too, for one too new to be in the history.
  def usual(index)
    [ budget(index), average, @bills_monthly ].max
  end

  # A category with rollover saves its budget until its last planned payment, so
  # that budget is not spent every month as well. Only what the category costs in
  # a typical month still leaves the cash: nothing for taxes paid a few times a
  # year. A category without rollover cannot save, so this holds only in the
  # month of the payment itself.
  def waiting?(index)
    rollover?(index) ? @payment_months.any? { |month| month >= index } : @payment_months.include?(index)
  end

  # Opens a month and returns the usual spending in it. `share` is the part of the
  # month still to come, below 1 only for the current one.
  def start_month(index, share: 1)
    @index = index
    @available = 0.to_d unless rollover?(index)
    @available += budget(index)

    expected = waiting?(index) ? [ usual(index), [ median, @bills_monthly ].max ].min : usual(index)

    if index.zero?
      @available = [ available - @spent, 0 ].max
      expected = [ [ expected - @spent, 0 ].max, expected * share ].min
    end

    @available = [ available - expected, 0 ].max
    expected
  end

  # Takes a planned payment out of the money this category has, and returns how
  # much of it that money covers.
  def cover(amount)
    covered = [ amount, available ].min
    @available -= covered
    covered
  end

  # Budget money still in the account at the end of the month that a later month
  # can use.
  def set_aside
    rollover?(@index) ? available : 0.to_d
  end

  private
    def rollover?(index)
      @rollovers[index]
    end

    def median_of(values)
      return 0.to_d if values.empty?

      sorted = values.sort
      middle = sorted.size / 2
      sorted.size.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    end
end
