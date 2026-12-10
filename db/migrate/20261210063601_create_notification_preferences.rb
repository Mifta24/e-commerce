class CreateNotificationPreferences < ActiveRecord::Migration[8.1]
  def change
    create_table :notification_preferences do |t|
      t.references :user, null: false, foreign_key: true
      t.string :kind, null: false
      t.boolean :push_enabled, null: false, default: true

      t.timestamps

      # Add a unique index on the combination of user_id and kind to ensure that each user can only have one preference per kind.
      t.index [ :user_id, :kind ], unique: true
    end
  end
end
