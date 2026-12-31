require "test_helper"

# Regression guards for the critical pages (Week 21, Day 3).
# See QueryCountTestHelper for what is counted and why there are two kinds of assertion.
class QueryBudgetTest < ActionDispatch::IntegrationTest
  setup do
    Product.destroy_all
    @category = Category.create!(name: "Sepatu")
  end

  # a product with a real image attached, like the ones a customer sees
  def create_product_with_image(name)
    product = Product.create!(name: name, description: "Deskripsi #{name}", price: 50_000, stock: 5, category: @category)
    product.image.attach(io: StringIO.new(PhotoTestHelper::SMALL_PNG), filename: "#{name.parameterize}.png", content_type: "image/png")
    product
  end

  # ---- home ---------------------------------------------------------------------------

  test "home: queries do not grow with the number of products (images are preloaded)" do
    2.times { |i| create_product_with_image("Awal #{i}") }

    assert_queries_do_not_grow(grow: -> { 10.times { |i| create_product_with_image("Tambahan #{i}") } }) do
      get root_url
      assert_response :success
    end
  end

  # ---- catalog ------------------------------------------------------------------------

  test "catalog: queries do not grow with the number of products on the page" do
    2.times { |i| create_product_with_image("Awal #{i}") }
    assert_queries_do_not_grow(grow: -> { 10.times { |i| create_product_with_image("Tambahan #{i}") } }) do
      get products_url
      assert_response :success
    end
  end

  test "catalog: stays within its query ceiling" do
    10.times { |i| create_product_with_image("Produk #{i}") }
    get products_url # warm up

    assert_queries_at_most(8) { get products_url }
  end

  # ---- buyer chat ---------------------------------------------------------------------

  # the buyer chat holds photo messages from both sides: the photo attachment and the sender
  # are the two things that used to be loaded one message at a time (40x N+1 on photos)
  def chat_with_photo_messages(count)
    @chat_buyer ||= User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @chat_admin ||= User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    conversation = Conversation.for_user(@chat_buyer)
    count.times do |i|
      sender = i.even? ? @chat_buyer : @chat_admin
      create_photo_message(conversation: conversation, user: sender, body: "Pesan #{i}")
    end
  end

  test "buyer chat: queries do not grow with the number of messages (photos and senders are preloaded)" do
    chat_with_photo_messages(3)
    sign_in_as @chat_buyer # before measuring: session setup is not part of the page

    assert_queries_do_not_grow(grow: -> { chat_with_photo_messages(10) }) do
      get conversation_path
      assert_response :success
    end
  end

  test "buyer chat: stays within its query ceiling" do
    chat_with_photo_messages(10)
    sign_in_as @chat_buyer
    get conversation_path # warm up

    # 14 = buyer chat, 10 photo messages from buyer and admin (2 auth + 4 layout badges + 8 page)
    assert_queries_at_most(14) { get conversation_path }
  end

  # ---- admin chat ---------------------------------------------------------------------

  test "admin chat: queries do not grow with the number of messages" do
    chat_with_photo_messages(3)
    conversation = Conversation.for_user(@chat_buyer)
    sign_in_as @chat_admin

    assert_queries_do_not_grow(grow: -> { chat_with_photo_messages(10) }) do
      get admin_conversation_path(conversation)
      assert_response :success
    end
  end

  # ---- admin dashboard ----------------------------------------------------------------

  # an order from a NEW buyer for a NEW low-stock product: every block of the dashboard gets one more row.
  # Even index: paid (best sellers). Odd index: pending with a submitted proof, which makes the status
  # badge ask the order for its payments (awaiting_verification?): that is what `includes(:payments)` is for.
  def dashboard_order(index)
    buyer = User.create!(name: "Pembeli #{index}", email_address: "pembeli#{index}@example.com", password: "password")
    product = Product.create!(name: "Laris #{index}", price: 10_000 + index, stock: 2)
    return create_completed_order(user: buyer, product: product) if index.even?

    create_order(user: buyer, product: product, status: :pending).tap { |order| add_manual_payments(order, 1, status: :submitted) }
  end

  test "admin dashboard: queries do not grow with the number of orders and products" do
    admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    2.times { |i| dashboard_order(i) }
    sign_in_as admin

    # 5 = the page limit of best sellers and recent orders: past it the rows stop growing
    assert_queries_do_not_grow(grow: -> { 3.times { |i| dashboard_order(10 + i) } }) do
      get admin_root_path
      assert_response :success
    end
  end

  test "admin dashboard: stays within its query ceiling" do
    admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    5.times { |i| dashboard_order(i) }
    sign_in_as admin
    get admin_root_path # warm up

    # 18 = admin dashboard, 5 orders (paid and pending): 2 auth + the rest is layout badges and page blocks (not itemised)
    assert_queries_at_most(18) { get admin_root_path }
  end

  # ---- admin order detail -------------------------------------------------------------

  # the database allows ONE active payment per order, so an order with many payments has a history of
  # rejected ones (a buyer who uploaded a wrong proof several times): that is the realistic shape
  def add_manual_payments(order, count, status: :rejected)
    count.times do |i|
      order.payments.create!(channel: :manual, status: status, note: ("Bukti tidak jelas" if status == :rejected), amount: order.total,
                             sender_name: "Pengirim #{i}", sender_bank: "BCA",
                             proof: { io: StringIO.new(PhotoTestHelper::SMALL_PNG), filename: "bukti#{i}.png", content_type: "image/png" })
    end
  end

  test "admin order detail: queries do not grow with the number of payments (proofs are preloaded)" do
    admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    order = create_order(user: buyer, product: Product.create!(name: "Barang", price: 10_000, stock: 5), status: :pending)
    add_manual_payments(order, 1)
    sign_in_as admin

    assert_queries_do_not_grow(grow: -> { add_manual_payments(order, 4) }) do
      get admin_order_path(order)
      assert_response :success
    end
  end

  # ---- buyer order history ------------------------------------------------------------

  # alternate paid and pending-with-proof orders: pending ones make the badge read the payments
  def buyer_orders(buyer, count)
    count.times do |i|
      product = Product.create!(name: "Riwayat #{buyer.id}-#{Order.count}-#{i}", price: 10_000, stock: 5)
      if i.even?
        create_completed_order(user: buyer, product: product)
      else
        create_order(user: buyer, product: product, status: :pending).tap { |order| add_manual_payments(order, 1, status: :submitted) }
      end
    end
  end

  test "buyer order history: queries do not grow with the number of orders (payments are preloaded)" do
    buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    buyer_orders(buyer, 2)
    sign_in_as buyer

    # 2 + 6 = 8 orders: still one page, so the rows on the page really do grow
    assert_queries_do_not_grow(grow: -> { buyer_orders(buyer, 6) }) do
      get orders_path
      assert_response :success
    end
  end

  test "buyer order history: stays within its query ceiling" do
    buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    buyer_orders(buyer, 10)
    sign_in_as buyer
    get orders_path # warm up

    # 9 = order history, 10 orders, first page. Pagination adds a COUNT for the page links, and .load removes the SELECT 1 that empty? would run: net zero.
    assert_queries_at_most(9) { get orders_path }
  end

  # ---- buyer favorites ----------------------------------------------------------------

  def buyer_favorites(buyer, count)
    count.times do
      product = create_product_with_image("Favorit #{Product.count}")
      buyer.favorites.create!(product: product)
    end
  end

  test "buyer favorites: queries do not grow with the number of favorites (images are preloaded)" do
    buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    buyer_favorites(buyer, 2)
    sign_in_as buyer

    # 2 + 6 = 8 favorites: still one page, so the cards on the page really do grow
    assert_queries_do_not_grow(grow: -> { buyer_favorites(buyer, 6) }) do
      get favorites_path
      assert_response :success
    end
  end

  test "buyer favorites: stays within its query ceiling" do
    buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    buyer_favorites(buyer, 12)
    sign_in_as buyer
    get favorites_path # warm up

    # 12 = favorites page, a full page of 12 products with images, before pagination
    assert_queries_at_most(12) { get favorites_path }
  end

  # ---- admin chat inbox ---------------------------------------------------------------

  def inbox_conversations(count)
    count.times do |i|
      buyer = User.create!(name: "Pembeli #{User.count}-#{i}", email_address: "inbox#{User.count}-#{i}@example.com", password: "password")
      Conversation.for_user(buyer).messages.create!(user: buyer, body: "halo #{i}")
    end
  end

  test "admin inbox: queries do not grow with the number of conversations (buyers are preloaded)" do
    admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    inbox_conversations(3)
    sign_in_as admin

    # 3 + 9 = 12 conversations: still one page, so the rows on the page really do grow
    assert_queries_do_not_grow(grow: -> { inbox_conversations(9) }) do
      get admin_conversations_path
      assert_response :success
    end
  end

  test "admin inbox: stays within its query ceiling" do
    admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    inbox_conversations(20)
    sign_in_as admin
    get admin_conversations_path # warm up

    # 13 = admin inbox, 20 conversations, before pagination (the header's COUNT is already in it)
    assert_queries_at_most(13) { get admin_conversations_path }
  end

  # ---- bounded columns ----------------------------------------------------------------

  # The product card shows id, name, price, stock and the cached rating numbers. It never shows the description
  # (a long text column), so a page of cards must not load it: SELECT only what the card needs.
  # product_list_selects = the SELECT list of every statement that reads products as records. Probes
  # (`SELECT 1 ... LIMIT 1` from any?/empty?) and COUNTs are not reads of records, so they are left out.
  # A page without pagination has no LIMIT, so LIMIT must not be what identifies a list query.
  def product_list_selects
    capture_queries { yield }
      .select { |sql| sql.start_with?("SELECT") && sql.include?(" FROM \"products\"") }
      .reject { |sql| sql.start_with?("SELECT 1 ") || sql.include?("COUNT(") }
      .map { |sql| sql.split(" FROM ").first }
  end

  def assert_cards_do_not_load_description(path)
    selects = product_list_selects { get path }
    assert_predicate selects, :any?, "no product list query found for #{path}"
    selects.each do |select_list|
      assert_no_match(/"products"\.\*|"description"/, select_list, "#{path} loads every product column, including description")
    end
  end

  def create_products_with_long_description(count)
    long_text = "Deskripsi panjang. " * 200
    count.times { |i| create_product_with_image("Kolom #{Product.count}-#{i}").update!(description: long_text) }
  end

  test "bounded columns: the catalog does not load the description" do
    create_products_with_long_description(3)

    assert_cards_do_not_load_description products_path
    assert_cards_do_not_load_description products_path(q: "Kolom")
    assert_cards_do_not_load_description products_path(category: @category.id)
    assert_cards_do_not_load_description products_path(sort: "rating")
  end

  test "bounded columns: the category page does not load the description" do
    create_products_with_long_description(3)

    assert_cards_do_not_load_description category_path(@category)
  end

  test "bounded columns: the favorites page does not load the description" do
    create_products_with_long_description(3)
    buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    buyer.favorites.create!(product: Product.first)
    sign_in_as buyer

    assert_cards_do_not_load_description favorites_path
  end

  # ---- category page ------------------------------------------------------------------
  # (not one of the 25 measured journeys: perf:measure's catalog_category is /products?category=, a different page)

  test "category page: queries do not grow with the number of products (images are preloaded)" do
    2.times { |i| create_product_with_image("Awal #{i}") }

    assert_queries_do_not_grow(grow: -> { 6.times { |i| create_product_with_image("Tambahan #{i}") } }) do
      get category_path(@category)
      assert_response :success
    end
  end

  test "category page: stays within its query ceiling" do
    12.times { |i| create_product_with_image("Produk #{i}") }
    get category_path(@category) # warm up

    # 7 = category page, a full page of 12 products, guest (category lookup, products, 4 for images, COUNT for the page links)
    assert_queries_at_most(7) { get category_path(@category) }
  end

  # ---- favorites are never loaded in bulk ---------------------------------------------

  # statements that read favorites ROWS without restricting them to products (a COUNT or a product_id filter is fine).
  # The favorites page itself is not checked: it reads them through a join, one page at a time.
  def unbounded_favorites_reads(path)
    capture_queries { get path }.select do |sql|
      sql.start_with?("SELECT") && sql.include?(" FROM \"favorites\"") && !sql.include?("COUNT(") && !sql.include?("\"favorites\".\"product_id\"")
    end
  end

  test "favorites: a user with many favorites never loads them all on other pages" do
    buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    create_products_with_long_description(3)
    30.times { |i| buyer.favorites.create!(product: create_product_with_image("Suka #{i}")) }
    sign_in_as buyer
    category_path_to_check = category_path(@category)
    product_to_check = product_path(Product.first)

    [ orders_path, conversation_path, products_path, category_path_to_check, product_to_check, root_path ].each do |path|
      reads = unbounded_favorites_reads(path)
      assert_empty reads, "#{path} reads every favorite of the user: #{reads.first}"
    end
  end

  # 21 = what the page costs today in the test environment, duplicate (cached) statements included.
  # If this fails after you added a query on purpose, raise the number and say why in the commit.
  test "home: stays within its query ceiling for a guest" do
    10.times { |i| create_product_with_image("Produk #{i}") }
    get root_url # warm up

    assert_queries_at_most(21) { get root_url }
  end
end
