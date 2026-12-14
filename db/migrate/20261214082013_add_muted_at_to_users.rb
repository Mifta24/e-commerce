class AddMutedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :muted_at, :datetime
  end
end
