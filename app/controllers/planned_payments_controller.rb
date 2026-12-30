class PlannedPaymentsController < ApplicationController
  before_action :require_preview_features!
  before_action :set_planned_payment, only: %i[edit update destroy]

  def new
    @planned_payment = Current.family.planned_payments.new(currency: Current.family.currency)
  end

  def create
    @planned_payment = Current.family.planned_payments.new(planned_payment_params.merge(currency: Current.family.currency))
    save_and_respond(:new)
  end

  def edit
  end

  def update
    @planned_payment.assign_attributes(planned_payment_params)
    save_and_respond(:edit)
  end

  def destroy
    @planned_payment.destroy!
    redirect_to cash_plan_path, notice: t(".success")
  end

  private
    # Saved from the modal: a refusal re-renders the form inside it, and a save
    # sends the page back to the plan.
    def save_and_respond(form)
      return render(form, status: :unprocessable_entity) unless @planned_payment.save

      respond_to do |format|
        format.html { redirect_to cash_plan_path, notice: t(".success") }
        format.turbo_stream do
          flash[:notice] = t(".success")
          render turbo_stream: turbo_stream.action(:redirect, cash_plan_path)
        end
      end
    end

    def set_planned_payment
      @planned_payment = Current.family.planned_payments.accessible_by(Current.user).find(params[:id])
    end

    # An account the user cannot see is refused like one that does not exist.
    def planned_payment_params
      params.require(:planned_payment).permit(:name, :kind, :due_on, :amount, :account_id, :category_id).tap do |permitted|
        if permitted[:account_id].present?
          permitted[:account_id] = Current.user.accessible_accounts.find(permitted[:account_id]).id
        end
      end
    end
end
