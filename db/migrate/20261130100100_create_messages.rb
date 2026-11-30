class CreateMessages < ActiveRecord::Migration[8.1]
  def change
    create_table :messages do |t|
      t.references :conversation, null: false, foreign_key: true
      # pengirim pesan (pembeli atau admin)
      t.references :user, null: false, foreign_key: true
      t.text :body, null: false
      # konteks opsional (Product atau Order): polymorphic = dua kolom, context_type dan context_id
      t.references :context, polymorphic: true
      # belum dipakai di tahap 1; disiapkan untuk penanda "belum dibaca" di tahap 2
      t.datetime :read_at

      t.timestamps
    end

    add_index :messages, [ :conversation_id, :created_at ]
  end
end
