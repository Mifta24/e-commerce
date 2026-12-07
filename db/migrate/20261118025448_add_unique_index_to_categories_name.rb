class AddUniqueIndexToCategoriesName < ActiveRecord::Migration[8.1]
  def change
    # adds a unique index on the name column of the categories table. It ensures no two categories have the same name,
    # preventing duplicate data. The index also uses the lower function so uniqueness is checked case-insensitively.
    add_index :categories, "lower(name)", unique: true, name: "index_categories_on_lower_name"
  end
end
