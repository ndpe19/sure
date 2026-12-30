# One large payment the family expects on a date: a tax bill, a car, a
# contribution to a retirement account. CashPlan puts it on the forecast.
class PlannedPayment < ApplicationRecord
  include Monetizable

  # The account a payment can leave from: bank accounts and cards.
  PAYING_ACCOUNT_TYPES = %w[Depository CreditCard].freeze

  belongs_to :family
  belongs_to :account, optional: true
  belongs_to :category, optional: true

  # expense: spending, paid for by the budget of its category first.
  # transfer: money moved to savings or investments. It leaves the cash but is
  #   not spending, so it has no category and no budget.
  enum :kind, { expense: "expense", transfer: "transfer" }

  monetize :amount

  before_validation :clear_category, if: :transfer?

  validates :name, presence: true, length: { maximum: 255 }
  validates :due_on, :currency, presence: true
  validates :amount, numericality: { greater_than: 0, less_than: 10**15 }
  validate :account_belongs_to_family
  validate :category_belongs_to_family

  scope :chronological, -> { order(:due_on, :created_at) }

  # A payment from an account the user cannot see stays hidden with it.
  scope :accessible_by, ->(user) {
    where(account_id: nil).or(where(account_id: Account.accessible_by(user).select(:id)))
  }

  private
    def clear_category
      self.category_id = nil
    end

    def account_belongs_to_family
      return if account.nil? && account_id.blank?

      errors.add(:account_id, :invalid) unless account && account.family_id == family_id && account.accountable_type.in?(PAYING_ACCOUNT_TYPES)
    end

    def category_belongs_to_family
      return if category.nil? && category_id.blank?

      errors.add(:category_id, :invalid) unless category && category.family_id == family_id
    end
end
