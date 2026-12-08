class CreateNotifications < ActiveRecord::Migration[8.1]
  def change
    create_table :notifications do |t|
      t.references :user, null: false, foreign_key: true
      t.string :kind, null: false
      t.references :notifiable, polymorphic: true, null: false
      t.datetime :read_at

      t.timestamps


      # Unique: rejects a second notification of the same kind about the same record for the same user,
      # so a job that runs twice (retry) cannot create a duplicate.
      t.index [ :user_id, :kind, :notifiable_type, :notifiable_id ], unique: true,
              name: "index_notifications_on_user_and_kind_and_notifiable"
      # Speeds up "unread notifications of user X" (the bell counter).
      t.index [ :user_id, :read_at ]
    end
  end
end
