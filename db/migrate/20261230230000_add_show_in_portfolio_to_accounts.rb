class AddShowInPortfolioToAccounts < ActiveRecord::Migration[8.1]
  # Null means the account's type decides (Account::PortfolioMembership).
  def change
    add_column :accounts, :show_in_portfolio, :boolean
  end
end
