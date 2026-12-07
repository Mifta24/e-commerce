class CreateConversations < ActiveRecord::Migration[8.1]
  def change
    create_table :conversations do |t|
      # one conversation per buyer: a unique index on user_id guarantees it at the database level
      t.references :user, null: false, foreign_key: true, index: { unique: true }
      # time of the last message, used to order the admin inbox
      t.datetime :last_message_at

      t.timestamps
    end
  end
end
