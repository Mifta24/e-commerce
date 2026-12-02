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
      t.datetime :submitted_at   # kapan permintaan berhasil dikirim ke gateway
      t.datetime :processed_at
      t.timestamps
   end
  #  index untuk memastikan satu pembayaran hanya punya satu refund aktif (requested/succeeded). index partial untuk status requested/succeeded. index unik untuk external_id bila terisi.
    add_index :refunds, :payment_id, unique: true, where: "status IN (0, 1)", name: "index_refunds_one_active_per_payment"
    add_index :refunds, :external_id, unique: true, where: "external_id IS NOT NULL"
  end
end
