class AddBodyToRatings < ActiveRecord::Migration[8.1]
  def change
    add_column :ratings, :body, :text
  end
end
