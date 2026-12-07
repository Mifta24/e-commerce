require "test_helper"

class RatingTest < ActiveSupport::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    create_order(user: @user, product: @product)   # completed
  end

  def build_rating(**attributes)
    Rating.new({ user: @user, product: @product, stars: 5 }.merge(attributes))
  end

  test "valid for a buyer with a completed order" do
    assert build_rating.valid?
  end

  test "stars must be an integer from 1 to 5" do
  [1, 5].each { |n| assert build_rating(stars: n).valid?, "#{n} should be valid" }
  [0, 6, nil, "4.5", "abc"].each { |n| refute build_rating(stars: n).valid?, "#{n.inspect} should be rejected" }
end
end