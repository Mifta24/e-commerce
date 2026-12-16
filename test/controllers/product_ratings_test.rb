require "test_helper"

# The rating section on the product page: summary, written reviews, and who sees the form.
class ProductRatingsTest < ActionDispatch::IntegrationTest
  setup do
    @product = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    @buyer   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    create_order(user: @buyer, product: @product)   # completed
  end

  # a completed buyer of @product with their own rating
  def rated_by(name, stars:, body: nil, created_at: Time.current)
    user = User.create!(name: name, email_address: "#{name.downcase}-#{SecureRandom.hex(3)}@example.com", password: "password")
    create_order(user: user, product: @product)
    Rating.create!(user: user, product: @product, stars: stars, body: body, created_at: created_at)
  end

  # ---- summary ----

  test "product without ratings says so" do
    get product_url(@product)

    assert_select "#rating", text: /Belum ada rating/
  end

  test "summary shows the average with a decimal comma and the count" do
    rated_by("Andi", stars: 5)
    rated_by("Sari", stars: 4)

    get product_url(@product)

    assert_select "#rating", text: /4,5/
    assert_select "#rating", text: /\(2 rating\)/
  end

  # ---- who sees the form ----

  test "guest sees a login link and no form" do
    get product_url(@product)

    assert_select "#rating form", count: 0
    assert_select "#rating a[href=?]", new_session_path
  end

  test "signed-in user without a completed order sees no form" do
    sign_in_as User.create!(name: "Sari", email_address: "sari@example.com", password: "password")

    get product_url(@product)

    assert_select "#rating form", count: 0
    assert_select "#rating", text: /Rating dibuka setelah pesanan selesai/
  end

  test "completed buyer sees an empty form that creates a rating" do
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating form[action=?]", product_rating_path(@product)
    assert_select "#rating form input[name=_method]", count: 0   # plain POST
    assert_select "#rating form input[type=submit][value=?]", "Beri Rating"
  end

  test "completed buyer with a rating gets the form pre-filled as an update" do
    Rating.create!(user: @buyer, product: @product, stars: 3, body: "Lumayan")
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating form input[name=_method][value=patch]"
    assert_select "#rating form input[type=radio][value='3'][checked]"
    assert_select "#rating form textarea", text: /Lumayan/
    assert_select "#rating form input[type=submit][value=?]", "Ubah Rating"
  end

  # ---- written reviews ----

  test "reviews list only shows ratings with text, newest first, with masked names" do
    rated_by("Andi", stars: 5, body: "Lama", created_at: 2.days.ago)
    rated_by("Sari", stars: 4, body: "Baru", created_at: 1.day.ago)
    rated_by("Tono", stars: 1)   # stars only

    get product_url(@product)

    reviews = css_select("#rating .review-card")
    assert_equal 2, reviews.size
    assert_match(/Sa\*\*\*/, reviews.first.text)
    assert_match(/Baru/, reviews.first.text)
    assert_no_match(/Tono|To\*\*\*/, response.body)
    assert_no_match(/Sari/, css_select("#rating .review-card").text)
  end

  test "review text is escaped, never run as HTML" do
    rated_by("Andi", stars: 5, body: "<script>alert(1)</script>")

    get product_url(@product)

    assert_select "#rating .review-card script", count: 0
    assert_includes response.body, "&lt;script&gt;alert(1)&lt;/script&gt;"
  end

  test "reviews are paginated five per page" do
    6.times { |i| rated_by("User#{i}", stars: 4, body: "Ulasan #{i}", created_at: i.hours.ago) }

    get product_url(@product)
    assert_select "#rating .review-card", 5

    get product_url(@product, reviews_page: 2)
    assert_select "#rating .review-card", 1
  end

  # ---- own review is shown once: in the "Ulasan Anda" panel, not again in the list ----

  test "owner's own review is shown once, in their panel, not in the reviews list" do
    Rating.create!(user: @buyer, product: @product, stars: 4, body: "Ulasan saya sendiri")
    sign_in_as @buyer

    get product_url(@product)

    # the text is also inside the edit form's textarea, so only count what is displayed as a paragraph
    shown = css_select("#rating p").select { |paragraph| paragraph.text.include?("Ulasan saya sendiri") }
    assert_equal 1, shown.size
    assert_select "#rating .review-card", 0
    assert_select "#rating .panel", text: /Ulasan Anda/
    assert_select "#rating .panel", text: /Ulasan saya sendiri/
  end

  test "owner still sees other buyers' reviews in the list, without their own" do
    Rating.create!(user: @buyer, product: @product, stars: 4, body: "Ulasan saya sendiri")
    rated_by("Sari", stars: 5, body: "Ulasan orang lain")
    sign_in_as @buyer

    get product_url(@product)

    cards = css_select("#rating .review-card")
    assert_equal 1, cards.size
    assert_match(/Ulasan orang lain/, cards.first.text)
    assert_no_match(/Ulasan saya sendiri/, cards.first.text)
  end

  test "owner's own review does not take a slot from the paginated list" do
    5.times { |i| rated_by("User#{i}", stars: 4, body: "Ulasan #{i}", created_at: (i + 1).hours.ago) }
    Rating.create!(user: @buyer, product: @product, stars: 4, body: "Ulasan saya sendiri")
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating .review-card", 5
    assert_select "#rating .pagination", 0   # 5 reviews from others fit on one page
  end

  test "other buyers and guests still see the owner's review in the list" do
    Rating.create!(user: @buyer, product: @product, stars: 4, body: "Ulasan Budi")

    get product_url(@product)
    assert_select "#rating .review-card", text: /Ulasan Budi/

    sign_in_as User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    get product_url(@product)
    assert_select "#rating .review-card", text: /Ulasan Budi/
  end

  test "owner's own rating still counts in the summary" do
    Rating.create!(user: @buyer, product: @product, stars: 4, body: "Ulasan saya sendiri")
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating", text: /\(1 rating\)/
  end

  test "odd page numbers do not break the page" do
    rated_by("Andi", stars: 5, body: "Bagus")

    get product_url(@product, reviews_page: "abc")
    assert_response :success

    get product_url(@product, reviews_page: 999)
    assert_response :success
  end

  # ---- stage 3: photo field in the form ----

  test "rating form has a labelled photo field for up to three images" do
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating form[enctype='multipart/form-data']"
    assert_select "#rating form input[type=file][name='rating[photos][]'][multiple][accept='image/jpeg,image/png,image/webp']"
    assert_select "#rating form label", text: "Foto (opsional, maks 3, JPG/PNG/WebP, maks 5 MB)"
  end

  test "owner with photos sees their thumbnails and that new photos replace them" do
    rating = Rating.new(user: @buyer, product: @product, stars: 4, body: "Bagus")
    rating.photos.attach(uploaded_photo)
    rating.save!
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating form img[alt='Foto ulasan']", 1
    assert_select "#rating form", text: /Memilih foto baru akan mengganti foto lama\./
  end

  test "rating form without photos does not show the replace note" do
    Rating.create!(user: @buyer, product: @product, stars: 4)
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating form img", 0
    assert_no_match "Memilih foto baru", response.body
  end

  # ---- stage 3: photos in the review list and hidden reviews ----

  # a completed buyer of @product whose rating has the given number of photos
  def rated_with_photos(name, photos: 1, **attributes)
    user = User.create!(name: name, email_address: "#{name.downcase}-#{SecureRandom.hex(3)}@example.com", password: "password")
    create_order(user: user, product: @product)
    Rating.new({ user: user, product: @product, stars: 4 }.merge(attributes)).tap do |rating|
      photos.times { |i| rating.photos.attach(uploaded_photo(name: "foto#{i}.png")) }
      rating.save!
    end
  end

  # number of SQL queries one request makes (schema and transaction noise excluded).
  # Cached queries still count: in tests the query cache can outlive a request, and an
  # N+1 is the same mistake whether or not the database is actually hit.
  def count_queries
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    count
  end

  test "photo-only review appears in the list with a thumbnail linking to the larger photo" do
    rating = rated_with_photos("Andi", photos: 1)

    get product_url(@product)

    links = css_select("#rating .review-card a[target=_blank][rel~=noopener]")
    assert_equal 1, links.size
    image = links.first.at_css("img[alt='Foto ulasan']")
    assert image, "the link should wrap the thumbnail"
    photo = rating.photos.first
    assert_equal product_rating_photo_path(@product, rating, photo, "medium"), links.first["href"]
    assert_equal product_rating_photo_path(@product, rating, photo, "thumb"), image["src"]

    get links.first["href"]
    assert_response :success
    assert_equal "image/webp", response.media_type
  end

  test "each photo of a review is shown" do
    rated_with_photos("Andi", photos: 3, body: "Lengkap")

    get product_url(@product)

    assert_select "#rating .review-card img[alt='Foto ulasan']", 3
  end

  test "a hidden review photo is available to its author only" do
    rating = rated_with_photos("Andi", status: :hidden)
    path = product_rating_photo_path(@product, rating, rating.photos.first, "thumb")

    get path
    assert_response :not_found

    sign_in_as rating.user
    get path
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
  end

  test "review without photos shows no images" do
    rated_by("Andi", stars: 5, body: "Tanpa foto")

    get product_url(@product)

    assert_select "#rating .review-card img", 0
  end

  test "photos in the review list do not add queries per review" do
    rated_with_photos("Andi", photos: 2, body: "Satu")
    get product_url(@product)   # warm up
    few = count_queries { get product_url(@product) }

    3.times { |i| rated_with_photos("User#{i}", photos: 2, body: "Lagi #{i}") }
    many = count_queries { get product_url(@product) }

    assert_equal few, many, "queries grew from #{few} to #{many}: preload users and photos in @reviews"
  end

  test "hidden review text and photos are not shown to other visitors, but its stars still count" do
    rated_by("Andi", stars: 5, body: "Bagus sekali")
    rated_with_photos("Sari", photos: 1, stars: 1, body: "rahasia", status: :hidden)

    get product_url(@product)

    assert_select "#rating .review-card", 1
    assert_no_match "rahasia", response.body
    assert_select "#rating img[alt='Foto ulasan']", 0
    assert_select "#rating", text: /\(2 rating\)/
    assert_select "#rating", text: /3,0/
  end

  test "owner of a hidden review sees it in their panel with the hidden note" do
    rating = Rating.new(user: @buyer, product: @product, stars: 2, body: "Ulasan saya", status: :hidden)
    rating.photos.attach(uploaded_photo)
    rating.save!
    sign_in_as @buyer

    get product_url(@product)

    assert_select "#rating", text: /Ulasan ini disembunyikan oleh admin\./
    assert_select "#rating .review-card", 0   # still not in the public list
    # shown in the panel itself, not only inside the collapsed edit form
    # (the form has the text in a <textarea> and thumbnails without a link)
    assert_select "#rating .panel p", text: /Ulasan saya/
    assert_select "#rating .panel a[target=_blank] img[alt='Foto ulasan']", 1
  end

  test "owner of a visible review does not see the hidden note" do
    Rating.create!(user: @buyer, product: @product, stars: 5, body: "Ulasan saya")
    sign_in_as @buyer

    get product_url(@product)

    assert_no_match "disembunyikan oleh admin", response.body
  end

  test "other signed-in buyers do not see the hidden note of someone else's review" do
    rated_by("Sari", stars: 1, body: "rahasia").hidden!
    sign_in_as @buyer

    get product_url(@product)

    assert_no_match "disembunyikan oleh admin", response.body
    assert_no_match "rahasia", response.body
  end
end
