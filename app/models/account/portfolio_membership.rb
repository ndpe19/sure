# Which accounts the portfolio shows. Investment and crypto accounts are there
# unless the user takes them out; a cash account is there only when the user
# adds it, such as a brokerage kept as savings. `show_in_portfolio` holds that
# choice, and null means the type decides.
#
# The choice changes what the portfolio reads and which holdings a provider
# sync keeps, and nothing else: the account keeps its type, so its balance,
# net worth, budgets, goals, cash plan and transfer kinds stay as they were.
module Account::PortfolioMembership
  extend ActiveSupport::Concern

  INVESTMENT_TYPES = %w[Investment Crypto].freeze
  CASH_TYPES = %w[Depository].freeze

  included do
    scope :portfolio_eligible, -> { where(accountable_type: INVESTMENT_TYPES + CASH_TYPES) }
    scope :in_portfolio, -> {
      portfolio_eligible.where("COALESCE(accounts.show_in_portfolio, accounts.accountable_type IN (?))", INVESTMENT_TYPES)
    }
  end

  def in_portfolio?
    return false unless accountable_type.in?(INVESTMENT_TYPES + CASH_TYPES)

    show_in_portfolio.nil? ? in_portfolio_by_default? : show_in_portfolio
  end

  def in_portfolio_by_default?
    accountable_type.in?(INVESTMENT_TYPES)
  end

  # A plain cash account earns no market return, and its spending and income are
  # not money taken from or put into investments.
  def portfolio_return_measurable?
    accountable_type.in?(INVESTMENT_TYPES) || cash_brokerage?
  end

  # A cash account with holdings: a brokerage the user keeps as savings. Its
  # entries do not say which rows are purchases, so its return is read from its
  # balances, and only a labelled row or a confirmed transfer is money in or out
  # (InvestmentStatement::Totals).
  def cash_brokerage?
    return false unless accountable_type.in?(CASH_TYPES)
    return @cash_brokerage if defined?(@cash_brokerage)

    @cash_brokerage = holdings.exists?
  end

  # Whether a provider's holdings are stored. An investment account keeps them
  # even when it is not shown, because its cash is its balance less its holdings.
  def keeps_provider_holdings?
    accountable_type.in?(INVESTMENT_TYPES) || in_portfolio?
  end

  # The cash the holdings list shows beside the positions. A cash account
  # counts its whole balance as cash, holdings included.
  def cash_beside_holdings
    return cash_balance.to_d if balance_type == :investment

    balance.to_d - current_holdings_total
  end
end
