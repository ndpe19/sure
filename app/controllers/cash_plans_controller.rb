class CashPlansController < ApplicationController
  before_action :require_preview_features!

  def show
    @plan = CashPlan.for(Current.user)
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.plan"), plan_path ], [ t(".title"), nil ] ]
  end

  # The income the forecast counts on and the minimum it warns below.
  def edit
    @settings = CashPlan::Settings.for(Current.user)
  end

  def update
    @settings = CashPlan::Settings.for(Current.user, settings_params)

    if @settings.save_for(Current.user)
      redirect_to cash_plan_path, notice: t(".success")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private
    def settings_params
      params.require(:cash_plan).permit(:minimum, :income_basis, :income_percentage, :income_amount)
    end
end
