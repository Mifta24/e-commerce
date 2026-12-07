class Rating < ApplicationRecord
  MAX_BODY = 1000

  belongs_to :user
  belongs_to :product

  normalizes :body, with: ->(text) { text.strip.presence }

  # numericality reads the raw form value, so "4.5" and "abc" are rejected
  validates :stars, numericality: {only_integer: true, in: 1..5}
  validates :user_id, uniqueness: {scope: :product_id, message: "hanya boleh memberi rating satu kali untuk setiap produk"}
  validates :body, length: { maximum: MAX_BODY }
  validate :must_have_purchased

  scope :with_review, -> {where.not(body: [nil, ""])}
  
  private

  def must_have_purchased
    return if user.nil? || product.nil? # if user or product is nil, skip the validation

    # unless runs the block when the condition is not met. Here, if the user has not
    # purchased the product, an error message is added to the rating.
    unless user.purchased?(product)
      errors.add(:base, "Hanya pelanggan yang sudah membeli produk ini yang boleh memberi rating")
    end
  end
end
