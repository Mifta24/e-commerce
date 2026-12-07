class CreateRefunds < ActiveRecord::Migration[8.1]
  def change
   create_table :refunds do |t|
      t.references :order,   null: false, foreign_key: true
      t.references :payment, null: false, foreign_key: true
      t.integer  :amount, null: false
      t.integer  :status, null: false, default: 0   # 0 requested, 1 succeeded, 2 failed
      t.string   :reason
      t.text     :note
      t.string   :external_id
      t.datetime :submitted_at   # when the request was successfully sent to the gateway
      t.datetime :processed_at
      t.timestamps
   end
  # index to ensure one payment has only one active refund (requested/succeeded): a partial index for the requested/succeeded statuses.
  # unique index on external_id when present.
    add_index :refunds, :payment_id, unique: true, where: "status IN (0, 1)", name: "index_refunds_one_active_per_payment"
    add_index :refunds, :external_id, unique: true, where: "external_id IS NOT NULL"
  end
end
