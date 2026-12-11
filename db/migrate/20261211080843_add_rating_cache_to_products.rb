class AddRatingCacheToProducts < ActiveRecord::Migration[8.1]
  def up
    add_column :products, :ratings_count, :integer, null: false, default: 0
    add_column :products, :ratings_stars_sum, :integer, null: false, default: 0

    # fill the numbers for ratings that already exist
    execute <<~SQL
      UPDATE products SET
        ratings_count     = (SELECT COUNT(*) FROM ratings WHERE ratings.product_id = products.id),
        ratings_stars_sum = (SELECT COALESCE(SUM(stars), 0) FROM ratings WHERE ratings.product_id = products.id)
    SQL
  end
  def down
    remove_column :products, :ratings_count
    remove_column :products, :ratings_stars_sum
  end
end
