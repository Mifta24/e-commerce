class AddCreatedAtIdIndexToProducts < ActiveRecord::Migration[8.1]
  def change
    add_index :products, [:created_at, :id], order: { created_at: :desc, id: :desc }, name: "index_products_on_created_at_and_id"
  end
end
