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
    [ 1, 5 ].each { |n| assert build_rating(stars: n).valid?, "#{n} should be valid" }
    [ 0, 6, nil, "4.5", "abc" ].each { |n| refute build_rating(stars: n).valid?, "#{n.inspect} should be rejected" }
  end

  # ---- verified purchase ----

  test "rejected for a user who never ordered the product" do
    stranger = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    rating = build_rating(user: stranger)

    refute rating.valid?
    assert_includes rating.errors[:base], "Hanya pelanggan yang sudah membeli produk ini yang boleh memberi rating"
  end

  test "rejected while the order is not completed yet, or was canceled" do
    %i[pending paid shipped canceled].each do |status|
      buyer = User.create!(name: "Andi", email_address: "andi-#{status}@example.com", password: "password")
      create_order(user: buyer, product: @product, status: status)

      refute build_rating(user: buyer).valid?, "#{status} order should not unlock rating"
    end
  end

  test "rejected for a product that is not in the completed order" do
    other_product = Product.create!(name: "Produk B", price: 20_000, stock: 3)

    refute build_rating(product: other_product).valid?
  end

  # ---- one rating per user per product ----

  test "a second rating for the same product is rejected" do
    build_rating.save!
    duplicate = build_rating(stars: 3)

    refute duplicate.valid?
    assert_includes duplicate.errors[:user_id], "hanya boleh memberi rating satu kali untuk setiap produk"
  end

  test "the database also refuses a duplicate that skips validation" do
    build_rating.save!

    assert_raises(ActiveRecord::RecordNotUnique) { build_rating(stars: 3).save!(validate: false) }
  end

  # ---- review text ----

  test "body is optional" do
    assert build_rating(body: nil).valid?
  end

  test "body of exactly MAX_BODY characters is accepted, one more is rejected" do
    assert build_rating(body: "a" * Rating::MAX_BODY).valid?
    refute build_rating(body: "a" * (Rating::MAX_BODY + 1)).valid?
  end

  test "whitespace-only body is stored as nil and trimmed otherwise" do
    assert_nil build_rating(body: "   \n ").body
    assert_equal "Bagus", build_rating(body: "  Bagus  ").body
  end

  test "with_review only returns ratings that have text" do
    with_text = build_rating(body: "Bagus").tap(&:save!)
    other_buyer = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    create_order(user: other_buyer, product: @product)
    Rating.create!(user: other_buyer, product: @product, stars: 4)   # stars only

    assert_equal [ with_text ], Rating.with_review.to_a
  end

  # ---- the database guards the rules too ----

  test "database refuses stars outside 1 to 5 even when validation is skipped" do
    rating = build_rating.tap(&:save!)

    [ 0, 6 ].each do |stars|
      assert_raises(ActiveRecord::StatementInvalid, "#{stars} should be refused") do
        Rating.transaction(requires_new: true) { rating.update_column(:stars, stars) }
      end
    end
    assert_equal 5, rating.reload.stars
  end
end
