class CreateConversations < ActiveRecord::Migration[8.1]
  def change
    create_table :conversations do |t|
      # satu percakapan per pembeli: indeks unik di user_id memastikannya di level database
      t.references :user, null: false, foreign_key: true, index: { unique: true }
      # waktu pesan terakhir, dipakai untuk mengurutkan inbox admin
      t.datetime :last_message_at

      t.timestamps
    end
  end
end
