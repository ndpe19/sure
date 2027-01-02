# The statement the portfolio pages read, narrowed to the account picked in
# the account filter.
module PortfolioScoped
  extend ActiveSupport::Concern

  private
    def set_statement
      statement = Current.family.investment_statement(user: Current.user)
      # The account filter only picks among the accounts the unfiltered page
      # already shows, so an id the user may not count is ignored.
      @filter_accounts = statement.investment_accounts.to_a.sort_by(&:name)
      @account = @filter_accounts.find { |account| account.id == params[:account_id] } if params[:account_id].present?
      @statement = @account ? Current.family.investment_statement(user: Current.user, account_ids: [ @account.id ]) : statement
    end
end
