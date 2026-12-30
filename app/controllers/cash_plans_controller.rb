class CashPlansController < ApplicationController
  before_action :require_preview_features!

  def show
    @plan = CashPlan.for(Current.user)
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.plan"), plan_path ], [ t(".title"), nil ] ]
  end

  # The minimum the forecast warns below.
  def edit
  end

  def update
    if Current.user.update_cash_plan_minimum(params.dig(:cash_plan, :minimum))
      redirect_to cash_plan_path, notice: t(".success")
    else
      @invalid = true
      render :edit, status: :unprocessable_entity
    end
  end
end
