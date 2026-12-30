# Chooses the accounts the portfolio shows.
class Portfolios::AccountSelectionsController < ApplicationController
  before_action :require_preview_features!
  before_action :set_selection

  def edit
  end

  def update
    @selection.update!(choices)

    redirect_to portfolio_path, notice: t(".success"), status: :see_other
  end

  private
    def set_selection
      @selection = Portfolio::AccountSelection.new(user: Current.user)
    end

    # { account id => shown? }. The selection ignores ids it does not list.
    def choices
      params.permit(accounts: {})[:accounts].to_h.transform_values { |value| value == "1" }
    end
end
