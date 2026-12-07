class CartItem < ApplicationRecord
  belongs_to :cart
  belongs_to :product

  validates :quantity,  numericality: { only_integer: true, greater_than: 0 }
  validate :quantity_within_stock

  def subtotal
    quantity * product.price
  end
  
  private
  def quantity_within_stock
    # Skip if product or quantity is nil, since this validation only applies when both are present
   return unless product && quantity  
   errors.add(:base, "#{product.name}: stok tersedia hanya #{product.stock}") if quantity > product.stock
  end
end
