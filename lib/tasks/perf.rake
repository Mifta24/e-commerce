# Realistic, repeatable data for the Week 21 performance measurements.
#
#   DB_NAME=e_commerce_perf bin/rails db:prepare     # create + load schema + base seeds
#   DB_NAME=e_commerce_perf bin/rails perf:seed      # add the bulk data
#   SCALE=2 DB_NAME=e_commerce_perf bin/rails perf:seed   # twice as much data
#
# To start over, drop the database:  DB_NAME=e_commerce_perf bin/rails db:drop
#
# Why insert_all and not Model.create?  Rating/Message/Favorite have validations and callbacks
# (purchase check, Action Cable broadcast, counter caches). Running them 50,000 times is slow and
# not what we are measuring. So we insert rows directly and recompute the cache columns ourselves.
class PerfSeed
  SEED = 20_260_101 # fixed: the same data every run, so measurements can be compared

  SIZES = {
    customers: 1_000,
    products: 5_000,
    orders: 8_000,
    top_level_comments: 6_000,
    replies: 4_000,
    favorites: 10_000,
    conversations: 300,
    misc_audit_logs: 5_000 # on top of the entries every order/payment gets
  }.freeze

  EXTRA_CATEGORIES = [ "Olahraga", "Kecantikan", "Mainan", "Buku", "Otomotif", "Dapur",
                       "Taman", "Hewan Peliharaan", "Kesehatan", "Alat Tulis", "Fotografi", "Musik" ].freeze

  # relative weights: most orders in a real shop end up completed
  STATUS_WEIGHTS = { "pending" => 10, "paid" => 8, "shipped" => 8, "delivered" => 8,
                     "completed" => 50, "canceled" => 10, "returned" => 6 }.freeze

  FIRST_NAMES = %w[Budi Siti Agus Dewi Rina Joko Putri Andi Wulan Eko Nina Fajar Maya Rizki Tia].freeze
  LAST_NAMES  = %w[Santoso Wijaya Lestari Pratama Hidayat Kusuma Saputra Rahma Nugroho Utami].freeze
  ADJECTIVES  = %w[Premium Klasik Ringan Kompak Elegan Ekonomis Modern Vintage Sporty Tahan-Air].freeze
  NOUNS       = [ "Kaos", "Jaket", "Sepatu", "Tas", "Topi", "Jam Tangan", "Lampu", "Botol", "Speaker",
                  "Dompet", "Headset", "Sarung Tangan", "Raket", "Buku Catatan", "Pot Tanaman" ].freeze
  SENTENCES   = [ "Dibuat dari bahan berkualitas tinggi yang awet dipakai.",
                  "Cocok untuk penggunaan sehari-hari maupun acara khusus.",
                  "Tersedia dalam berbagai pilihan warna dan ukuran.",
                  "Desain ringkas yang mudah dipadukan dengan gaya apa pun.",
                  "Sudah melewati pemeriksaan kualitas sebelum dikirim.",
                  "Garansi toko 7 hari jika barang tidak sesuai deskripsi." ].freeze
  REVIEWS     = [ "Barang sesuai deskripsi, pengiriman cepat.", "Kualitas bagus untuk harganya.",
                  "Lumayan, tapi kemasan kurang rapi.", "Sangat puas, pasti beli lagi.",
                  "Warna sedikit berbeda dari foto.", "Awet dan nyaman dipakai." ].freeze
  CUSTOMER_MSGS = [ "Halo, apakah stoknya masih ada?", "Kapan pesanan saya dikirim?",
                    "Bisa tolong cek status pembayaran saya?", "Terima kasih, barangnya sudah sampai.",
                    "Apakah bisa ganti ukuran?" ].freeze
  ADMIN_MSGS    = [ "Halo, stok masih tersedia ya kak.", "Pesanan Anda sedang kami proses.",
                    "Pembayaran sudah kami terima, terima kasih.", "Baik, akan kami bantu cek.",
                    "Silakan kirim foto barangnya ya kak." ].freeze
  CITIES = [ [ "Bandung", "Jawa Barat", "40111" ], [ "Jakarta", "DKI Jakarta", "10110" ],
             [ "Surabaya", "Jawa Timur", "60111" ], [ "Medan", "Sumatera Utara", "20111" ],
             [ "Makassar", "Sulawesi Selatan", "90111" ] ].freeze

  def initialize(scale: 1)
    @rng = Random.new(SEED)
    @sizes = SIZES.transform_values { |n| (n * scale).to_i }
    @now = Time.current
  end

  def call
    guard!
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    old_logger = ActiveRecord::Base.logger
    ActiveRecord::Base.logger = nil # thousands of INSERT lines would drown the output

    ActiveRecord::Base.transaction do
      # db:prepare only runs db/seeds.rb in some situations (e.g. not after db:drop in the same command).
      # Loading it here (it is idempotent) makes the result identical however the database was prepared.
      step("base seeds") { quietly { load Rails.root.join("db/seeds.rb") } }
      step("categories") { seed_categories }
      step("users")      { seed_users }
      step("products")   { seed_products }
      step("orders + items") { seed_orders }
      step("ratings")    { seed_ratings }
      step("comments")   { seed_comments }
      step("favorites")  { seed_favorites }
      step("chats")      { seed_conversations }
      step("payments")   { seed_payments }
      step("audit logs") { seed_audit_logs }
      step("cache columns") { refresh_caches }
    end
    step("ANALYZE") { connection.execute("ANALYZE") } # fresh planner statistics: needed before any EXPLAIN

    ActiveRecord::Base.logger = old_logger
    report(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started)
  end

  private

  def connection = ActiveRecord::Base.connection

  # Safety rail: this task writes tens of thousands of rows. It only runs on a database named *_perf.
  def guard!
    db = connection.current_database
    abort "perf:seed refuses to run on '#{db}'. Use DB_NAME=e_commerce_perf (see top of this file)." unless db.end_with?("_perf")
    abort "'#{db}' is already seeded. Drop it and start again for a clean run." if User.exists?([ "email_address LIKE ?", "perf-%" ])
  end

  def step(label)
    print "  #{label.ljust(16)}"
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    puts format("%.1fs", Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
  end

  # --- helpers -------------------------------------------------------------------------------------

  def quietly
    original = $stdout
    $stdout = StringIO.new
    yield
  ensure
    $stdout = original
  end

  # Reserve primary keys up front, so rows can reference each other (order_items -> orders) without
  # needing RETURNING. nextval advances the real sequence, so later normal inserts will not collide.
  def reserve_ids(table, count)
    connection.select_values("SELECT nextval(pg_get_serial_sequence('#{table}', 'id')) FROM generate_series(1, #{count})").map(&:to_i)
  end

  def bulk(model, rows)
    rows.each_slice(1_000) { |slice| model.insert_all!(slice) }
  end

  def ago(max_days) = @now - @rng.rand(max_days * 86_400)

  def pick(array) = array[@rng.rand(array.size)]

  def weighted(weights)
    roll = @rng.rand(weights.values.sum)
    weights.each { |key, weight| return key if (roll -= weight) < 0 }
  end

  # Popularity is skewed: a few products get most of the orders/favorites (rand ** 2 favours small numbers).
  # Real shops look like this, and it makes "best seller" and counters meaningful.
  def popular_product_id = @popular[(@popular.size * @rng.rand**2).floor]

  # --- seeding steps -------------------------------------------------------------------------------

  def seed_categories
    EXTRA_CATEGORIES.each { |name| Category.find_or_create_by!(name: name) }
    @category_ids = Category.pluck(:id)
  end

  def seed_users
    # one bcrypt hash reused for everyone (cost 4): hashing 1,000 passwords properly would take minutes
    digest = BCrypt::Password.create("password123", cost: BCrypt::Engine::MIN_COST).to_s
    ids = reserve_ids("users", @sizes[:customers])
    rows = ids.each_with_index.map do |id, i|
      at = ago(365)
      { id: id, email_address: "perf-#{i}@example.test", password_digest: digest,
        name: "#{pick(FIRST_NAMES)} #{pick(LAST_NAMES)}", role: User.roles["customer"],
        phone: format("0812%08d", i), created_at: at, updated_at: at }
    end
    bulk(User, rows)
    @customer_ids = ids
    @admin = User.admin.first || User.create!(email_address: "admin@example.com", name: "Admin Toko",
                                               role: :admin, password: "password123")
  end

  def seed_products
    ids = reserve_ids("products", @sizes[:products])
    @product_info = {} # id => [name, price]
    rows = ids.each_with_index.map do |id, i|
      at = ago(365)
      name = "#{pick(NOUNS)} #{pick(ADJECTIVES)} #{i + 1}"
      price = @rng.rand(15..800) * 1_000
      @product_info[id] = [ name, price ]
      { id: id, name: name, description: SENTENCES.sample(3, random: @rng).join(" "), price: price,
        stock: @rng.rand(20) == 0 ? 0 : @rng.rand(1..120), category_id: pick(@category_ids),
        created_at: at, updated_at: at }
    end
    bulk(Product, rows)
    @popular = ids.shuffle(random: @rng)
  end

  def seed_orders
    order_ids = reserve_ids("orders", @sizes[:orders])
    orders = []
    items = []
    @order_meta = [] # [id, status, created_at, total], used by payments and audit logs
    @sold_items = [] # [user_id, product_id, order_created_at] of finished orders, used for ratings

    order_ids.each do |id|
      user_id = pick(@customer_ids)
      created = ago(180)
      status = weighted(STATUS_WEIGHTS)
      city, province, postal = pick(CITIES)
      product_ids = Array.new(@rng.rand(1..4)) { popular_product_id }.uniq
      total = 0
      product_ids.each do |product_id|
        name, price = @product_info[product_id]
        quantity = weighted({ 1 => 70, 2 => 22, 3 => 8 })
        total += price * quantity
        items << { order_id: id, product_id: product_id, product_name: name, quantity: quantity,
                   unit_price: price, created_at: created, updated_at: created }
        # only completed orders count as a purchase (User#purchased? uses orders.completed)
        @sold_items << [ user_id, product_id, created ] if status == "completed"
      end

      @order_meta << [ id, status, created, total ]
      shipped = %w[shipped delivered completed returned].include?(status)
      orders << { id: id, user_id: user_id, status: Order.statuses[status], total: total,
                  recipient_name: "Penerima #{id}", phone: "081200000000", street: "Jl. Contoh No. #{id % 200 + 1}",
                  city: city, province: province, postal_code: postal,
                  invoice_number: format("INV/%s/%06d", created.strftime("%Y%m%d"), id), # same format as Order#assign_invoice_number
                  courier: shipped ? "JNE" : nil, tracking_number: shipped ? "JNE#{id}" : nil,
                  shipped_at: shipped ? created + 2.days : nil,
                  delivered_at: %w[delivered completed].include?(status) ? created + 4.days : nil,
                  completed_at: status == "completed" ? created + 5.days : nil, reminded_at: nil,
                  created_at: created, updated_at: created }
    end
    bulk(Order, orders)
    bulk(OrderItem, items)
  end

  def seed_ratings
    seen = Set.new
    rows = []
    @sold_items.each do |user_id, product_id, order_at|
      next if @rng.rand > 0.45 || !seen.add?([ user_id, product_id ]) # a user rates a product once (unique index)

      at = [ order_at + 7.days, @now ].min
      rows << { user_id: user_id, product_id: product_id, stars: weighted({ 5 => 45, 4 => 30, 3 => 12, 2 => 7, 1 => 6 }),
                body: @rng.rand < 0.6 ? pick(REVIEWS) : nil, status: @rng.rand < 0.05 ? 1 : 0,
                created_at: at, updated_at: at }
    end
    bulk(Rating, rows)
    @rating_count = rows.size
  end

  def seed_comments
    top_ids = reserve_ids("comments", @sizes[:top_level_comments])
    top = top_ids.map do |id|
      at = ago(180)
      { id: id, user_id: pick(@customer_ids), product_id: popular_product_id, parent_id: nil,
        body: pick(REVIEWS), status: @rng.rand < 0.03 ? 1 : 0, created_at: at, updated_at: at }
    end
    bulk(Comment, top)
    @top_comment_ids = top_ids

    reply_ids = reserve_ids("comments", @sizes[:replies])
    replies = reply_ids.map do |id|
      parent = pick(top)
      at = [ parent[:created_at] + @rng.rand(1..72).hours, @now ].min
      { id: id, user_id: @rng.rand < 0.3 ? @admin.id : pick(@customer_ids), product_id: parent[:product_id], # a reply must be on the same product
        parent_id: parent[:id], body: pick(ADMIN_MSGS), status: 0, created_at: at, updated_at: at }
    end
    bulk(Comment, replies)
  end

  def seed_favorites
    seen = Set.new
    rows = []
    while rows.size < @sizes[:favorites]
      pair = [ pick(@customer_ids), popular_product_id ]
      next unless seen.add?(pair)

      at = ago(180)
      rows << { user_id: pair[0], product_id: pair[1], created_at: at, updated_at: at }
    end
    bulk(Favorite, rows)
  end

  def seed_conversations
    owners = @customer_ids.sample(@sizes[:conversations], random: @rng) # one conversation per customer (unique index)
    conv_ids = reserve_ids("conversations", owners.size)
    conversations = []
    messages = []
    conv_ids.zip(owners).each do |conv_id, owner_id|
      at = ago(120)
      @rng.rand(5..40).times do |n|
        at += @rng.rand(1..90).minutes
        from_customer = n.even?
        messages << { conversation_id: conv_id, user_id: from_customer ? owner_id : @admin.id,
                      body: pick(from_customer ? CUSTOMER_MSGS : ADMIN_MSGS), context_type: nil, context_id: nil,
                      read_at: at < @now - 7.days ? at + 1.hour : nil, created_at: at, updated_at: at }
      end
      conversations << { id: conv_id, user_id: owner_id, last_message_at: at, created_at: at, updated_at: at }
    end
    bulk(Conversation, conversations)
    bulk(Message, messages)
  end

  # One payment per order (the unique index allows only one active payment per order anyway).
  # The admin order list does includes(:payments) and the dashboard counts submitted payments,
  # so without these rows those pages would look faster than they really are.
  def seed_payments
    plan = @order_meta.filter_map do |meta|
      kind = case meta[1]
             when "pending"  then weighted({ "none" => 50, "submitted" => 25, "waiting" => 25 })
             when "canceled" then weighted({ "none" => 50, "expired" => 50 })
             else "confirmed"
             end
      [ meta, kind ] unless kind == "none"
    end
    ids = reserve_ids("payments", plan.size)

    @confirmed_payments = [] # [payment_id, order_id, amount, at]
    rows = plan.zip(ids).map do |(meta, kind), pid|
      order_id, _status, created, total = meta
      gateway = kind != "submitted" && (kind != "confirmed" || @rng.rand < 0.7)
      at = [ created + @rng.rand(1..180).minutes, @now ].min
      @confirmed_payments << [ pid, order_id, total, at ] if kind == "confirmed"
      { id: pid, order_id: order_id, amount: total,
        sender_name: gateway ? nil : "Pengirim #{order_id}", sender_bank: gateway ? nil : "BCA",
        status: Payment.statuses[kind], note: nil,
        reviewed_at: kind == "confirmed" && !gateway ? at + 1.hour : nil,
        channel: Payment.channels[gateway ? "gateway" : "manual"],
        external_id: gateway ? "perf-ch-#{pid}" : nil, pay_url: gateway ? "https://pay.example.test/#{pid}" : nil,
        failure_reason: nil, paid_at: kind == "confirmed" ? at : nil, created_at: at, updated_at: at }
    end
    bulk(Payment, rows)
  end

  # The admin audit page paginates and filters this table, so it must be big enough to matter.
  # Actions come from AuditLog::ACTIONS; order/payment entries mirror what the real flows write.
  def seed_audit_logs
    rows = []
    add = lambda do |action, type, id, at, details = {}|
      rows << { actor_id: @admin.id, action: action, auditable_type: type, auditable_id: id, details: details,
                ip_address: "10.0.0.#{@rng.rand(1..254)}", created_at: [ at, @now ].min }
    end

    @confirmed_payments.each do |pid, order_id, amount, at|
      add.call("payment.confirmed", "Payment", pid, at + 1.hour, { "order_id" => order_id, "amount" => amount })
    end
    @order_meta.each do |id, status, created, _total|
      add.call("order.shipped", "Order", id, created + 2.days) if %w[shipped delivered completed returned].include?(status)
      add.call("order.delivered", "Order", id, created + 4.days) if %w[delivered completed returned].include?(status)
      add.call("order.completed", "Order", id, created + 5.days) if status == "completed"
      add.call("order.canceled", "Order", id, created + 1.day) if status == "canceled"
    end
    @sizes[:misc_audit_logs].times do
      at = ago(180)
      case @rng.rand(3)
      when 0 then add.call("product.updated", "Product", popular_product_id, at, { "name" => "x", "changes" => { "price" => [ 1, 2 ] } })
      when 1 then add.call("admin.signed_in", "User", @admin.id, at)
      else        add.call("comment.hidden", "Comment", pick(@top_comment_ids), at)
      end
    end
    bulk(AuditLog, rows)
  end

  # These columns are normally maintained by callbacks (counter_cache / Rating#refresh_product_rating_cache).
  # insert_all skips callbacks, so we recompute them in one statement each.
  def refresh_caches
    connection.execute("UPDATE products SET favorites_count = (SELECT COUNT(*) FROM favorites WHERE favorites.product_id = products.id)")
    connection.execute(<<~SQL)
      UPDATE products SET
        ratings_count     = (SELECT COUNT(*) FROM ratings WHERE ratings.product_id = products.id),
        ratings_stars_sum = (SELECT COALESCE(SUM(stars), 0) FROM ratings WHERE ratings.product_id = products.id)
    SQL
  end

  def report(seconds)
    puts "\nDone in #{seconds.round(1)}s on #{connection.current_database}:"
    [ Category, User, Product, Order, OrderItem, Payment, Rating, Comment, Favorite, Conversation, Message, AuditLog ].each do |model|
      puts format("  %-14s %8d", model.name.pluralize, model.count)
    end
  end
end

namespace :perf do
  desc "Bulk-seed realistic volume for performance measurement (only on a *_perf database)"
  task seed: :environment do
    PerfSeed.new(scale: ENV.fetch("SCALE", "1").to_f).call
  end
end
