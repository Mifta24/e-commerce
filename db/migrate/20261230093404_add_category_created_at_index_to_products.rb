class AddCategoryCreatedAtIndexToProducts < ActiveRecord::Migration[8.1]
  def change
    add_index :products, [:category_id, :created_at], order: { created_at: :desc }, name: "index_products_on_category_id_and_created_at"
  end
end
