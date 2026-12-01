class CreateWebhookEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :webhook_events do |t|
      t.string   :provider,            null: false
      t.string   :event_id,            null: false
      t.string   :event_type,          null: false
      t.string   :payment_external_id
      t.text     :payload
      t.integer  :outcome   # 0 applied, 1 ignored; kosong selama belum selesai diproses
      t.datetime :processed_at
      t.timestamps
    end

    add_index :webhook_events, %i[provider event_id], unique: true
    add_index :webhook_events, :payment_external_id
  end
end