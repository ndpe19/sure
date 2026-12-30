# The user's choice of the accounts the portfolio shows.
class Portfolio::AccountSelection
  def initialize(user:)
    @user = user
  end

  # Every account the portfolio could show this user: investment accounts
  # first, then cash accounts.
  def accounts
    @accounts ||= user.family.accounts.visible.included_in_reports.included_in_finances_for(user)
      .portfolio_eligible.includes(:accountable, :account_providers, logo_attachment: :blob)
      .sort_by { |account| [ account.in_portfolio_by_default? ? 0 : 1, NameSortKey.for(account.name), account.id ] }
  end

  # The choice is stored on the account, so only someone who may edit the
  # account can change it.
  def editable?(account)
    editable_ids.include?(account.id)
  end

  # `choices` is { account id => shown? }; an account it does not name keeps
  # its choice.
  def update!(choices)
    added = []

    Account.transaction do
      accounts.each do |account|
        shown = choices.fetch(account.id, account.in_portfolio?)
        next if !editable?(account) || shown == account.in_portfolio?

        account.update!(show_in_portfolio: (shown unless shown == account.in_portfolio_by_default?))
        added << account if shown
      end
    end

    added.each { |account| import_stored_holdings(account) }
  end

  private
    attr_reader :user

    def editable_ids
      @editable_ids ||= user.family.accounts.writable_by(user).pluck(:id).to_set
    end

    # The provider's last snapshot is already stored, so the positions of an
    # added account do not have to wait for the next sync.
    def import_stored_holdings(account)
      linked_ids = account.account_providers.select { |link| link.provider_type == "SimplefinAccount" }.map(&:provider_id)
      linked_ids << account.simplefin_account_id

      linked_ids.compact.uniq.each { |id| SimplefinHoldingsApplyJob.perform_later(id) }
    end
end
