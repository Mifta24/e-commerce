class Category < ApplicationRecord
  # Validates that the category name is present and unique.
  validates :name, presence: true, uniqueness: true
  # A category can have many products. If the category is deleted, its products are kept
  # and their category_id column is set to null.
  has_many :products, dependent: :nullify
end
