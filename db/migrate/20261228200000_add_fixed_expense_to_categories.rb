class AddFixedExpenseToCategories < ActiveRecord::Migration[8.1]
  def change
    add_column :categories, :fixed_expense, :boolean, default: false, null: false
  end
end
