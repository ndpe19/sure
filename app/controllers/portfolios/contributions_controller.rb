# The transactions behind the portfolio's "Net contributions" figure, for the
# period and account the page shows.
class Portfolios::ContributionsController < ApplicationController
  # Before Periodable's set_period, as in PortfoliosController.
  before_action :require_preview_features!

  include Periodable
  include PortfolioScoped

  before_action :set_statement

  def show
    @contributions = @statement.contributions(period: @period)
    @net_contributions = @statement.net_contributions(period: @period)
    @starting_balances = @statement.starting_balances(period: @period)
    @security_transfers = @statement.security_transfers(period: @period)
  end
end
