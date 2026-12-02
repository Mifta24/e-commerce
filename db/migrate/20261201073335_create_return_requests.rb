class CreateReturnRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :return_requests do |t|
      t.references :order, null: false, foreign_key: true
      t.references :user,  null: false, foreign_key: true
      t.integer :status, null: false, default: 0
      t.string  :reason, null: false
      t.text    :description
      t.text    :admin_note
      t.text    :internal_note
      t.string  :return_courier
      t.string  :return_tracking_number
      t.datetime :approved_at
      t.datetime :ship_back_deadline
      t.datetime :shipped_back_at
      t.datetime :received_at
      t.datetime :resolved_at
      t.references :refund, foreign_key: true
      t.timestamps
    end

    add_index :return_requests, :order_id, unique: true, where: "status <> 7",
              name: "index_return_requests_one_open_per_order"
  end
end