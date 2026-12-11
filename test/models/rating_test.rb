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

  # ---- stage 3: status and photos ----

  # a new user with a completed order for @product, so they may rate it
  def another_buyer(name)
    User.create!(name: name, email_address: "#{name.downcase}@example.com", password: "password").tap do |user|
      create_order(user: user, product: @product)
    end
  end

  def photo_file(content: "x", type: "image/png", name: "ulasan.png")
    { io: StringIO.new(content), filename: name, content_type: type, identify: false }
  end

  # build_rating with photos attached (not saved yet)
  def build_rating_with_photos(*files, **attributes)
    build_rating(**attributes).tap { |rating| files.each { |file| rating.photos.attach(file) } }
  end

  test "new ratings are visible by default" do
    assert build_rating.tap(&:save!).reload.visible?
  end

  test "status can be hidden and back to visible" do
    rating = build_rating.tap(&:save!)

    rating.hidden!
    assert rating.reload.hidden?
    rating.visible!
    assert rating.reload.visible?
  end

  test "photos are optional and up to MAX_PHOTOS are accepted" do
    assert_equal 3, Rating::MAX_PHOTOS
    assert build_rating_with_photos.valid?
    assert build_rating_with_photos(*Array.new(Rating::MAX_PHOTOS) { photo_file }).valid?
  end

  test "more than MAX_PHOTOS photos is rejected" do
    rating = build_rating_with_photos(*Array.new(Rating::MAX_PHOTOS + 1) { photo_file })

    refute rating.valid?
    assert_includes rating.errors[:photos], "maksimal 3 foto"
  end

  test "photo must be JPG, PNG, or WebP" do
    %w[image/jpeg image/png image/webp].each do |type|
      assert build_rating_with_photos(photo_file(type: type)).valid?, "#{type} should be accepted"
    end

    rating = build_rating_with_photos(photo_file(type: "image/gif", name: "a.gif"))
    refute rating.valid?
    assert_includes rating.errors[:photos], "harus berformat JPG, PNG, atau WebP"
  end

  test "photo over 5 MB is rejected, exactly 5 MB is accepted" do
    assert build_rating_with_photos(photo_file(content: "x" * 5.megabytes)).valid?

    rating = build_rating_with_photos(photo_file(content: "x" * (5.megabytes + 1)))
    refute rating.valid?
    assert_includes rating.errors[:photos], "maksimal 5 MB per foto"
  end

  test "saved photos are kept with the rating" do
    rating = build_rating_with_photos(photo_file, photo_file)
    rating.save!

    assert_equal 2, rating.reload.photos.count
  end

  test "with_review includes photo-only ratings and excludes stars-only ones" do
    photo_only = build_rating_with_photos(photo_file).tap(&:save!)
    with_text  = Rating.create!(user: another_buyer("Sari"), product: @product, stars: 4, body: "Bagus")
    Rating.create!(user: another_buyer("Tono"), product: @product, stars: 3)   # stars only

    assert_equal [ photo_only, with_text ].sort_by(&:id), Rating.with_review.order(:id).to_a
  end

  test "a rating with both text and photos is listed once" do
    rating = build_rating_with_photos(photo_file, photo_file, body: "Bagus").tap(&:save!)

    assert_equal [ rating ], Rating.with_review.to_a
  end

  test "with_review still includes hidden ratings; visible.with_review does not" do
    shown  = build_rating(body: "Bagus").tap(&:save!)
    hidden = Rating.create!(user: another_buyer("Sari"), product: @product, stars: 1, body: "Kasar", status: :hidden)

    assert_equal [ shown, hidden ].sort_by(&:id), Rating.with_review.order(:id).to_a
    assert_equal [ shown ], Rating.visible.with_review.to_a
  end

  test "database requires a status" do
    rating = build_rating.tap(&:save!)

    assert_raises(ActiveRecord::NotNullViolation) do
      Rating.transaction(requires_new: true) { rating.update_column(:status, nil) }
    end
  end

  # ---- stage 4: the product's cached numbers follow every change ----

  def cache
    @product.reload.values_at(:ratings_count, :ratings_stars_sum)
  end

  test "creating a rating updates the product cache" do
    build_rating(stars: 5).save!

    assert_equal [ 1, 5 ], cache
  end

  test "changing stars updates the cache without changing the count" do
    rating = build_rating(stars: 5).tap(&:save!)

    rating.update!(stars: 2)

    assert_equal [ 1, 2 ], cache
  end

  test "editing only the text keeps the cache the same" do
    rating = build_rating(stars: 4).tap(&:save!)

    rating.update!(body: "Ternyata bagus")

    assert_equal [ 1, 4 ], cache
  end

  test "hidden ratings stay in the cache" do
    rating = build_rating(stars: 5).tap(&:save!)

    rating.hidden!

    assert_equal [ 1, 5 ], cache
  end

  test "destroying a rating updates the cache" do
    rating = build_rating(stars: 5).tap(&:save!)

    rating.destroy!

    assert_equal [ 0, 0 ], cache
  end

  test "several buyers add up" do
    build_rating(stars: 5).save!
    Rating.create!(user: another_buyer("Sari"), product: @product, stars: 3)
    Rating.create!(user: another_buyer("Tono"), product: @product, stars: 4)

    assert_equal [ 3, 12 ], cache
  end

  test "destroying the user removes their stars from the cache" do
    build_rating(stars: 5).save!
    sari = another_buyer("Sari")
    Rating.create!(user: sari, product: @product, stars: 3)

    sari.orders.destroy_all   # orders would otherwise block deleting the user
    sari.destroy!

    assert_equal [ 1, 5 ], cache
  end

  # In the app a product that was ever ordered cannot be deleted (order_items: restrict_with_error),
  # so the order items are removed first. What matters: the ratings' after_commit runs after the
  # product row is already gone, and that must not raise.
  test "destroying the product with its ratings does not raise" do
    build_rating(stars: 5).save!
    OrderItem.where(product: @product).delete_all

    assert_nothing_raised { @product.destroy! }
    assert_equal 0, Rating.where(product_id: @product.id).count
  end

  test "a rating that fails validation leaves the cache alone" do
    build_rating(stars: 5).save!

    refute build_rating(stars: 1).save   # duplicate for the same user

    assert_equal [ 1, 5 ], cache
  end

  # ---- owner's decision 2026-12-11: a returned order does not allow rating ----

  test "a buyer whose only order was returned cannot rate" do
    returner = User.create!(name: "Dewi", email_address: "dewi@example.com", password: "password")
    create_order(user: returner, product: @product, status: :returned)

    refute build_rating(user: returner).valid?
  end

  test "a rating made before the return can no longer be edited, but its stars still count" do
    rating = build_rating(stars: 2).tap(&:save!)
    Order.where(user: @user).update_all(status: Order.statuses[:returned])

    refute rating.update(stars: 5)
    assert_equal [ 1, 2 ], @product.reload.values_at(:ratings_count, :ratings_stars_sum)
  end
end
