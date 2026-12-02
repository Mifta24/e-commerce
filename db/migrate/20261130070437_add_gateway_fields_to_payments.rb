class AddGatewayFieldsToPayments < ActiveRecord::Migration[8.1]
  def up
  add_column :payments, :channel, :integer, null: false, default: 0 # 0 = manual, 1 = gateway
    add_column :payments, :external_id, :string
    add_column :payments, :pay_url, :string
    add_column :payments, :failure_reason, :string
    add_column :payments, :paid_at, :datetime

    # id tagihan di gateway: unik bila terisi (pembayaran manual tidak punya)
    add_index :payments, :external_id, unique: true, where: "external_id IS NOT NULL"

    # pembayaran gateway tidak punya pengirim
    change_column_null :payments, :sender_name, true
    change_column_null :payments, :sender_bank, true

    # status aktif sekarang: submitted (0), confirmed (1), waiting (3)
    remove_index :payments, name: "index_payments_one_active_per_order"
    add_index :payments, :order_id, unique: true, where: "status IN (0, 1, 3)",
              name: "index_payments_one_active_per_order"
  end
  def down
     remove_index :payments, name: "index_payments_one_active_per_order"
    add_index :payments, :order_id, unique: true, where: "status IN (0, 1)",
              name: "index_payments_one_active_per_order"

    change_column_null :payments, :sender_bank, false
    change_column_null :payments, :sender_name, false

    remove_index :payments, :external_id
    remove_column :payments, :paid_at
    remove_column :payments, :failure_reason
    remove_column :payments, :pay_url
    remove_column :payments, :external_id
    remove_column :payments, :channel
  end
end
