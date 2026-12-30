module CashPlansHelper
  # Whole units: a forecast is not exact to the cent.
  def cash_plan_money(plan, amount, sign: nil)
    formatted = Money.new(amount, plan.currency).format(precision: 0)
    sign && amount.round.nonzero? ? "#{sign}#{formatted}" : formatted
  end

  # How a planned payment is paid for, as [ text, tone ] pairs.
  def cash_plan_payment_notes(plan, payment)
    notes = []
    if payment.from_savings.positive?
      notes << [ t("cash_plans.payment.from_savings", amount: cash_plan_money(plan, payment.from_savings), account: payment.planned_payment.account.name), :neutral ]
    end
    return notes if payment.covered.nil? || payment.from_cash.zero?

    category = payment.planned_payment.category&.name
    notes << if payment.uncovered.round.zero?
      [ t("cash_plans.payment.covered", category: category), :success ]
    elsif payment.covered.round.zero?
      [ t("cash_plans.payment.not_covered"), :warning ]
    else
      [ t("cash_plans.payment.partly_covered", covered: cash_plan_money(plan, payment.covered), category: category, uncovered: cash_plan_money(plan, payment.uncovered)), :warning ]
    end
  end
end
