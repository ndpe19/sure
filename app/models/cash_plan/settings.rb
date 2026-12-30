# How one user wants their cash plan calculated: the income it counts on and the
# cash it warns below. Stored in the user's preferences.
class CashPlan::Settings
  include ActiveModel::Model
  include ActiveModel::Attributes

  # automatic: the lower of the budgeted income and the average month.
  # percentage: a share of the budgeted income.
  # fixed: one amount for every month.
  INCOME_BASES = %w[automatic percentage fixed].freeze
  MAX_AMOUNT = 10**15

  attribute :minimum, default: 0
  attribute :income_basis, :string, default: "automatic"
  attribute :income_percentage, default: 100
  attribute :income_amount

  validates :income_basis, inclusion: { in: INCOME_BASES }
  validates :minimum, numericality: { greater_than_or_equal_to: 0, less_than: MAX_AMOUNT }
  validates :income_percentage, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 500 }, if: :percentage?
  validates :income_amount, numericality: { greater_than_or_equal_to: 0, less_than: MAX_AMOUNT }, if: :fixed?

  # The setting that is not in use is not sent by the form and keeps its value.
  def self.for(user, changes = {})
    new(user.cash_plan_preferences.slice(*attribute_names).merge(changes.to_h.stringify_keys))
  end

  def percentage?
    income_basis == "percentage"
  end

  def fixed?
    income_basis == "fixed"
  end

  def save_for(user)
    return false unless valid?

    user.update_cash_plan_preferences(attributes.compact.transform_values(&:to_s))
    true
  end

  # The income of a month with this budgeted income and average.
  def income(budgeted:, average:)
    return income_amount.to_d if fixed?

    known = [ budgeted, average ].select(&:positive?)
    return known.min || 0.to_d unless percentage?

    (budgeted.positive? ? budgeted : average) * income_percentage.to_d / 100
  end
end
