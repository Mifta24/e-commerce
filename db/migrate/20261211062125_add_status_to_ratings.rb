class AddStatusToRatings < ActiveRecord::Migration[8.1]
  def change
    add_column :ratings, :status, :integer, null: false, default: 0
  end
end
