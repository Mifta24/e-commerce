# Table owned by the fake gateway (not the store's): imitates a payment provider's database.
class CreateFakeGatewayCharges < ActiveRecord::Migration[8.1]
  def change
    create_table :fake_gateway_charges do |t|
      t.string  :external_id, null: false
      t.integer :amount,      null: false
      t.integer :status,      null: false, default: 0 # 0 unpaid, 1 paid, 2 failed, 3 expired, 4 canceled
      t.string  :return_url
      t.timestamps
    end
    add_index :fake_gateway_charges, :external_id, unique: true
  end
end
