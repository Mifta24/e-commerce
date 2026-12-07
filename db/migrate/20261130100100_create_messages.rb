class CreateMessages < ActiveRecord::Migration[8.1]
  def change
    create_table :messages do |t|
      t.references :conversation, null: false, foreign_key: true
      # message sender (buyer or admin)
      t.references :user, null: false, foreign_key: true
      t.text :body, null: false
      # optional context (Product or Order): polymorphic = two columns, context_type and context_id
      t.references :context, polymorphic: true
      # not used in stage 1; prepared for the "unread" marker in stage 2
      t.datetime :read_at

      t.timestamps
    end

    add_index :messages, [ :conversation_id, :created_at ]
  end
end
