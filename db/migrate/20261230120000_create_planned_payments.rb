class CreatePlannedPayments < ActiveRecord::Migration[8.1]
  def change
    create_table :planned_payments, id: :uuid do |t|
      t.references :family, null: false, foreign_key: { on_delete: :cascade }, type: :uuid
      t.references :account, foreign_key: { on_delete: :nullify }, type: :uuid
      t.references :category, foreign_key: { on_delete: :nullify }, type: :uuid
      t.string :name, null: false
      t.string :kind, null: false, default: "expense"
      t.date :due_on, null: false
      t.decimal :amount, precision: 19, scale: 4, null: false
      t.string :currency, null: false
      t.timestamps

      t.index [ :family_id, :due_on ]
      t.check_constraint "amount > 0", name: "chk_planned_payments_amount_positive"
      t.check_constraint "kind IN ('expense', 'transfer')", name: "chk_planned_payments_kind"
    end
  end
end
