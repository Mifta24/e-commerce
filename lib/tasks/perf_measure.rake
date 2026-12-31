# Week 21, Day 1: measure how long each user journey takes and how many SQL queries it runs.
#
#   DB_NAME=e_commerce_perf bin/rails perf:measure                 # prints a table, saves JSON
#   LABEL=after-indexes DB_NAME=e_commerce_perf bin/rails perf:measure
#   RUNS=15 DB_NAME=e_commerce_perf bin/rails perf:measure
#
# Method (this is what makes the numbers repeatable):
#   * Requests go through the full Rails stack (middleware, routing, controller, view) using an
#     integration session, so there is no network or browser noise.
#   * Each journey is requested once as a warm-up ("first": code loading, template compile), then RUNS
#     more times. We report the MEDIAN, because one slow outlier should not decide the result.
#   * Rails.cache is replaced with an in-process MemoryStore: every run starts with an empty, identical
#     cache and the real Redis (shared with Sidekiq) is never touched. NEVER call Rails.cache.clear here.
#   * Query counts are exact, and more stable than milliseconds: use them to confirm an N+1 is gone.
#   * Only runs on a *_perf database, so the numbers always refer to the same seeded data.
class PerfMeasure
  RUNS = Integer(ENV.fetch("RUNS", 15))

  # Budgets: a journey passes when BOTH its median time and its query count are within budget.
  #
  # Time: server time only. Public pages 100 ms, admin pages 200 ms, so network + browser rendering
  # still fit in a "feels instant" ~300 ms total. At 5,000 products almost everything is far below
  # this, so time only starts to bite on the big (SCALE=10) database. Queries are the strict budget.
  #
  # Queries: set from the count a page SHOULD need, measured on 2026-12-30 by listing the SQL of each page:
  #   * public layout adds almost nothing; a catalog page needs ~6 (categories, count, page, images).
  #   * the ADMIN layout runs 9 queries on every page (2 for auth + 7 nav badge counts, favorites and cart),
  #     so an admin page cannot go below ~14 today (page ~5 + layout 9). Budget 12 = page (~5) + layout cut
  #     to ~7 or fewer (Day 4 caching can shrink the badge counts further).
  # A budget is meant to FAIL today where there is a known fix: that failure is the to-do list.
  BUDGETS = {
    "home"                 => { ms: 100, queries: 12 }, # today 20: 9x image N+1 (Day 3) + a query that always returns nothing
    "catalog"              => { ms: 100, queries: 7 },  # today 6: at the floor, this budget guards against regressions
    "catalog_search"       => { ms: 100, queries: 7 },
    "catalog_top_rated"    => { ms: 100, queries: 7 },
    "catalog_category"     => { ms: 100, queries: 7 },
    "product_detail"       => { ms: 100, queries: 13 }, # fixed ceiling: product, 2 comment counts, comments+replies+their users, reviews+their users+photos, image, category. Checked: 0 comments = 6, 135 comments + 68 reviews = 13, so it does not grow with data (not an N+1)
    "admin_dashboard"      => { ms: 200, queries: 18 }, # today 22: many separate COUNTs and .any? checks that could merge
    "admin_orders"         => { ms: 200, queries: 12 }, # today 14: 9 of them are layout queries, not the order list
    "admin_orders_status"  => { ms: 200, queries: 12 },
    "admin_audit_logs"     => { ms: 200, queries: 12 },

    # PROVISIONAL (added 2026-12-31 for Day 3 coverage, set BEFORE looking at the numbers). Buyer pages share the
    # public layout (~6 queries: auth, notifications, chat badge, favorites, cart); admin pages the admin layout (~9).
    # Revise each one once its floor is known. The "repeat" column is what finds an N+1, not the budget.
    "buyer_orders"            => { ms: 100, queries: 12 },
    "buyer_order_detail"      => { ms: 100, queries: 17 },
    "buyer_favorites"         => { ms: 100, queries: 12 },
    "buyer_conversation"      => { ms: 100, queries: 12 },
    "buyer_product_detail"    => { ms: 100, queries: 22 },
    "admin_customers"         => { ms: 200, queries: 14 },
    "admin_customer_detail"   => { ms: 200, queries: 16 },
    "admin_order_detail"      => { ms: 200, queries: 16 },
    "admin_comments"          => { ms: 200, queries: 14 },
    "admin_comment_reports"   => { ms: 200, queries: 14 },
    "admin_products"          => { ms: 200, queries: 14 },
    "admin_ratings"           => { ms: 200, queries: 14 },
    "admin_conversations"     => { ms: 200, queries: 14 },
    "admin_conversation_detail" => { ms: 200, queries: 14 },
    "admin_return_requests"   => { ms: 200, queries: 14 }
  }.freeze

  # A page that does not answer 200 is skipped and reported, never measured.
  class JourneyFailed < StandardError; end

  Journey = Struct.new(:name, :user, :path)

  def initialize(label:)
    @label = label
  end

  def call
    guard!
    isolate_environment!
    sessions = Hash.new { |hash, user| hash[user] = login_session(user) } # logs in once per user, on first use

    puts "Measuring #{journeys.size} journeys, 1 warm-up + #{RUNS} runs each, on #{db_name} ..."
    skipped = []
    results = journeys.filter_map do |journey|
      print "  #{journey.name.ljust(27)}"
      begin
        result = measure(journey, sessions[journey.user])
        puts format("%7.1f ms  %3d queries", result[:median_ms], result[:queries])
        result
      rescue JourneyFailed => e
        puts "SKIPPED: #{e.message}"
        skipped << "#{journey.name}: #{e.message}"
        nil
      end
    end

    print_report(results)
    puts "\nSkipped (not measured): #{skipped.join('; ')}" if skipped.any?
    save(results)
  end

  private

  def db_name = ActiveRecord::Base.connection.current_database

  def guard!
    abort "perf:measure refuses to run on '#{db_name}'. Use DB_NAME=e_commerce_perf." unless db_name.end_with?("_perf")
    abort "perf:measure only runs in development." unless Rails.env.development?
    abort "The perf database is empty. Run perf:seed first." if Product.count < 1_000
  end

  # Make the conditions identical on every run, and keep logging from distorting the timing.
  def isolate_environment!
    store = ActiveSupport::Cache::MemoryStore.new
    Rails.cache = store
    ActionController::Base.cache_store = store # fragment caching uses this one
    ActionController::Base.allow_forgery_protection = false # lets the script POST the login form

    # development.rb enables verbose_query_logs (a backtrace per query) and logs every SQL line.
    # Both cost time that production does not pay. Notifications still fire, so we can still count.
    ActiveRecord.verbose_query_logs = false
    ActiveSupport::LogSubscriber.logger = Logger.new(nil, level: Logger::FATAL)
  end

  def new_session
    ActionDispatch::Integration::Session.new(Rails.application).tap { |s| s.host! "localhost" }
  end

  # :guest has no session; :admin logs in as the seeded admin; a String is a buyer's e-mail address.
  def login_session(user)
    return new_session if user == :guest

    email = user == :admin ? "admin@example.com" : user
    new_session.tap do |s|
      s.post "/session", params: { email_address: email, password: "password123" }
      unless s.response.redirect?
        abort "Login as #{email} failed: POST /session answered #{s.response.status} (a redirect was expected). " \
              "The real cause is in log/development.log: a 500 is usually an exception such as a pending migration " \
              "(run `DB_NAME=#{db_name} bin/rails db:migrate:status`); a 200 usually means wrong credentials."
      end
      check = user == :admin ? "/admin" : "/profile"
      s.get check
      abort "Session for #{email} is not authenticated (#{check} answered #{s.response.status})." unless s.response.status == 200
    end
  end

  # --- what we measure ------------------------------------------------------------------------------

  def journeys
    @journeys ||= begin
      r = Rails.application.routes.url_helpers
      hot = Product.order(ratings_count: :desc, id: :asc).first # worst case: most reviews
      category = Category.joins(:products).group("categories.id").order(Arel.sql("COUNT(*) DESC")).first
      [
        Journey.new("home",                :guest, "/"),
        Journey.new("catalog",             :guest, r.products_path),
        Journey.new("catalog_search",      :guest, r.products_path(q: "Premium")),
        Journey.new("catalog_top_rated",   :guest, r.products_path(sort: "rating", min_rating: "4")),
        Journey.new("catalog_category",    :guest, r.products_path(category: category.id)),
        Journey.new("product_detail",      :guest, r.product_path(hot)),
        Journey.new("admin_dashboard",     :admin, r.admin_root_path),
        Journey.new("admin_orders",        :admin, r.admin_orders_path),
        Journey.new("admin_orders_status", :admin, r.admin_orders_path(status: "completed")),
        Journey.new("admin_audit_logs",    :admin, r.admin_audit_logs_path)
      ] + buyer_and_more_admin_journeys(r, hot)
    end
  end

  # Day 3 coverage: the logged-in buyer's pages and more admin pages. Each buyer is chosen as the one with
  # the MOST data for that page (worst case), so an N+1 cannot hide behind a small account.
  def buyer_and_more_admin_journeys(r, hot)
    email_of = ->(id) { User.where(id: id).pick(:email_address) }
    top_user = ->(model) { model.group(:user_id).order(Arel.sql("COUNT(*) DESC")).limit(1).pick(:user_id) }

    order_buyer = top_user.call(Order)
    fav_buyer = top_user.call(Favorite)
    chat_id = Message.group(:conversation_id).order(Arel.sql("COUNT(*) DESC")).limit(1).pick(:conversation_id)
    chat_buyer = Conversation.where(id: chat_id).pick(:user_id)
    big_order = OrderItem.joins(:order).where(orders: { user_id: order_buyer })
                         .group(:order_id).order(Arel.sql("COUNT(*) DESC")).limit(1).pick(:order_id)
    # a buyer who completed an order containing the hot product: sees "can rate" and their own rating
    hot_buyer = OrderItem.joins(:order).where(product_id: hot.id, orders: { status: Order.statuses[:completed] }).pick("orders.user_id")

    [
      Journey.new("buyer_orders",          email_of.call(order_buyer), r.orders_path),
      Journey.new("buyer_order_detail",    email_of.call(order_buyer), r.order_path(big_order)),
      Journey.new("buyer_favorites",       email_of.call(fav_buyer),   r.favorites_path),
      Journey.new("buyer_conversation",    email_of.call(chat_buyer),  r.conversation_path),
      Journey.new("buyer_product_detail",  email_of.call(hot_buyer),   r.product_path(hot)),
      Journey.new("admin_customers",       :admin, r.admin_customers_path),
      Journey.new("admin_customer_detail", :admin, r.admin_customer_path(order_buyer)),
      Journey.new("admin_order_detail",    :admin, r.admin_order_path(big_order)),
      Journey.new("admin_comments",        :admin, r.admin_comments_path),
      Journey.new("admin_comment_reports", :admin, r.admin_comment_reports_path),
      Journey.new("admin_products",        :admin, r.admin_products_path),
      Journey.new("admin_ratings",         :admin, r.admin_ratings_path),
      Journey.new("admin_conversations",   :admin, r.admin_conversations_path),
      Journey.new("admin_conversation_detail", :admin, r.admin_conversation_path(chat_id)),
      Journey.new("admin_return_requests", :admin, r.admin_return_requests_path)
    ]
  end

  # One request, with everything we want to know about it.
  def request(session, path)
    sql_events = []
    action = {}
    sql_sub = ActiveSupport::Notifications.subscribe("sql.active_record") do |event|
      sql_events << event unless %w[SCHEMA TRANSACTION].include?(event.payload[:name])
    end
    action_sub = ActiveSupport::Notifications.subscribe("process_action.action_controller") { |event| action = event.payload }

    GC.start # collect garbage BEFORE the clock starts, so a GC pause does not land inside one request
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    status = session.get(path)
    ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000

    raise JourneyFailed, "#{path} answered #{status}, expected 200 (a redirect or error page is not measured)" unless status == 200

    # a "CACHE" hit never reached PostgreSQL (Rails query cache), so it is counted separately
    executed = sql_events.reject { |e| e.payload[:cached] || e.payload[:name] == "CACHE" }
    repeats = executed.map { |e| normalize(e.payload[:sql]) }.tally
    repeat_sql, repeat_count = repeats.max_by { |_, count| count }
    slowest = executed.max_by(&:duration)

    { ms: ms, queries: executed.size, cached: sql_events.size - executed.size,
      db_ms: action[:db_runtime].to_f, view_ms: action[:view_runtime].to_f,
      kb: session.response.body.bytesize / 1024.0,
      repeat: repeat_count.to_i, repeat_sql: repeat_sql.to_s,
      slowest_ms: slowest&.duration.to_f, slowest_sql: slowest ? normalize(slowest.payload[:sql]) : "" }
  ensure
    ActiveSupport::Notifications.unsubscribe(sql_sub) if sql_sub
    ActiveSupport::Notifications.unsubscribe(action_sub) if action_sub
  end

  # Replace literal values so "WHERE id = 5" and "WHERE id = 9" count as the same statement.
  # Many identical statements in one request is the signature of an N+1.
  def normalize(sql)
    sql.gsub(/'(?:[^']|'')*'/, "?").gsub(/\b\d+(?:\.\d+)?\b/, "?").gsub(/\(\?(?:,\s*\?)*\)/, "(?)").squish
  end

  def measure(journey, session)
    first = request(session, journey.path)
    runs = Array.new(RUNS) { request(session, journey.path) }
    times = runs.map { |r| r[:ms] }
    budget = BUDGETS.fetch(journey.name)
    last = runs.last

    result = {
      name: journey.name, user: (journey.user.is_a?(String) ? "buyer" : journey.user.to_s), path: journey.path,
      first_ms: first[:ms].round(1), median_ms: median(times).round(1),
      min_ms: times.min.round(1), max_ms: times.max.round(1),
      queries: median(runs.map { |r| r[:queries] }).round, cached_queries: last[:cached],
      db_ms: median(runs.map { |r| r[:db_ms] }).round(1), view_ms: median(runs.map { |r| r[:view_ms] }).round(1),
      kb: last[:kb].round(1), repeat: last[:repeat], repeat_sql: last[:repeat_sql],
      slowest_ms: last[:slowest_ms].round(1), slowest_sql: last[:slowest_sql],
      budget_ms: budget[:ms], budget_queries: budget[:queries]
    }
    result[:verdict] = verdict(result)
    result
  end

  def median(values)
    sorted = values.sort
    mid = sorted.size / 2
    sorted.size.odd? ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0
  end

  def verdict(result)
    over = []
    over << "time" if result[:median_ms] > result[:budget_ms]
    over << "queries" if result[:queries] > result[:budget_queries]
    over.empty? ? "ok" : "OVER #{over.join('+')}"
  end

  # --- output ---------------------------------------------------------------------------------------

  def print_report(results)
    puts "\nBaseline '#{@label}'  (median of #{RUNS}; first = warm-up request)\n\n"
    puts format("%-27s %-6s %8s %8s %16s %7s %6s %7s %7s %6s  %s",
                "journey", "as", "first", "median", "min-max", "queries", "repeat", "db ms", "view ms", "KB", "budget")
    results.each do |r|
      puts format("%-27s %-6s %8.1f %8.1f %16s %7d %6d %7.1f %7.1f %6.1f  %s",
                  r[:name], r[:user], r[:first_ms], r[:median_ms], "#{r[:min_ms]}-#{r[:max_ms]}",
                  r[:queries], r[:repeat], r[:db_ms], r[:view_ms], r[:kb],
                  "#{r[:verdict]} (<=#{r[:budget_ms]}ms, <=#{r[:budget_queries]}q)")
    end

    puts "\nRepeated statements (repeat >= 5: an N+1 suspect) and the slowest query per journey:"
    results.each do |r|
      puts "  #{r[:name]}"
      puts "    repeated x#{r[:repeat]}: #{r[:repeat_sql][0, 120]}" if r[:repeat] >= 5
      puts "    slowest #{r[:slowest_ms]} ms: #{r[:slowest_sql][0, 120]}"
    end
  end

  def save(results)
    dir = Rails.root.join("tmp/perf")
    FileUtils.mkdir_p(dir)
    file = dir.join("#{@label}-#{Time.current.strftime('%Y%m%d-%H%M%S')}.json")
    meta = {
      label: @label, at: Time.current.iso8601, database: db_name, runs: RUNS,
      git: `git rev-parse --short HEAD`.strip + (`git status --porcelain`.strip.empty? ? "" : "+uncommitted"),
      ruby: RUBY_VERSION, rails: Rails.version, perform_caching: ActionController::Base.perform_caching,
      cache_store_for_measuring: Rails.cache.class.name,
      rows: { products: Product.count, orders: Order.count, ratings: Rating.count, comments: Comment.count,
              audit_logs: AuditLog.count }
    }
    File.write(file, JSON.pretty_generate(meta: meta, journeys: results))
    puts "\nSaved #{file.relative_path_from(Rails.root)}  (perform_caching=#{meta[:perform_caching]})"
  end
end

namespace :perf do
  desc "Measure time and SQL query count per user journey (only on a *_perf database)"
  task measure: :environment do
    PerfMeasure.new(label: ENV.fetch("LABEL", "baseline")).call
  end
end
