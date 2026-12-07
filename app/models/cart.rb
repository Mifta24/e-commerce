class Cart < ApplicationRecord
  belongs_to :user, optional: true
  has_many :cart_items, dependent: :destroy
  has_many :products, through: :cart_items
  has_secure_token :token

  # Add a product to the cart; if the product is already in the cart, its quantity is increased
  def add_product(product, quantity = 1)
    item = cart_items.find_or_initialize_by(product: product)
    item.quantity = item.persisted? ? item.quantity + quantity : quantity
    item.save
    item
    # A duplicate raises ActiveRecord::RecordNotUnique, so we can retry
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # Move all items from another cart into this one, then delete the other cart
  def absorb(other_cart)
    other_cart.cart_items.find_each do |item|
      add_product(item.product, item.quantity)
    end
    other_cart.destroy
  end

  def total_items = cart_items.sum(:quantity)

  def total = cart_items.includes(:product).sum(&:subtotal)

end
