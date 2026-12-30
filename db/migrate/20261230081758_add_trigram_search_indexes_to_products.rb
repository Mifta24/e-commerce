class AddTrigramSearchIndexesToProducts < ActiveRecord::Migration[8.1]
  def change
    enable_extension "pg_trgm"
    add_index :products, :name, using: :gin, opclass: :gin_trgm_ops, name: "index_products_on_name_trgm"
    add_index :products, :description, using: :gin, opclass: :gin_trgm_ops, name: "index_products_on_description_trgm"
  end
end
