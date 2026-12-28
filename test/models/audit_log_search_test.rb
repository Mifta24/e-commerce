require "test_helper"

# How the admin audit page narrows the list down: by object (an order, a product...), by who did it, and by date.
class AuditLogSearchTest < ActiveSupport::TestCase
  setup do
    @rina    = User.create!(name: "Rina Admin", email_address: "rina@toko.test", password: "password", role: :admin)
    @dedi    = User.create!(name: "Dedi Staf", email_address: "dedi@gudang.test", password: "password", role: :admin)
    @buyer   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @buyer, product: @product, status: :pending)
    @other   = create_order(user: @buyer, product: @product, status: :pending)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_s")
  end

  teardown { Current.reset }

  def log!(action, auditable, details = {}, as: nil)
    Current.session = as&.sessions&.create!
    AuditLog.record!(action, auditable, details)
  ensure
    Current.reset
  end

  # ---- for_order: entries about an order are found through the order itself AND through order_id in details ----

  test "for_order finds entries written on the order and entries that only carry its order_id" do
    on_order  = log!("order.shipped", @order)                                         # the order is the object
    on_pay    = log!("payment.confirmed", @payment, { "order_id" => @order.id })      # the order is only in details
    elsewhere = log!("order.shipped", @other, { "order_id" => @other.id })

    found = AuditLog.for_order(@order.id)

    assert_includes found, on_order
    assert_includes found, on_pay
    assert_not_includes found, elsewhere
  end

  test "for_order does not mix up an order with a different kind of object that has the same id" do
    product_with_same_id = Product.create!(name: "Produk B", price: 1000, stock: 1)
    # only the type + id are looked at, so a Product #n must never be returned for Order #n
    entry = log!("product.created", product_with_same_id)

    assert_not_includes AuditLog.for_order(product_with_same_id.id), entry
  end

  test "for_order compares ids as numbers, so order 1 does not match order 12" do
    entry = log!("payment.confirmed", @payment, { "order_id" => @order.id * 10 + 1 })

    assert_not_includes AuditLog.for_order(@order.id), entry
  end

  # ---- for_object: a kind of object (Product, Category...) and, optionally, one of them ----

  test "OBJECT_TYPES only names real models" do
    AuditLog::OBJECT_TYPES.each do |type|
      assert type.safe_constantize, "#{type} is not a model"
    end
  end

  test "for_object with a kind and a number finds only that object" do
    other_product = Product.create!(name: "Produk B", price: 1000, stock: 1)
    mine   = log!("product.updated", @product)
    theirs = log!("product.updated", other_product)

    found = AuditLog.for_object("Product", @product.id)

    assert_includes found, mine
    assert_not_includes found, theirs
  end

  test "for_object with only a kind finds every object of that kind and nothing of another kind" do
    on_product  = log!("product.created", @product)
    on_category = log!("category.created", Category.create!(name: "Baju"))

    found = AuditLog.for_object("Product")

    assert_includes found, on_product
    assert_not_includes found, on_category
  end

  test "for_object does not mix up two kinds that share the same number" do
    category = Category.create!(id: @product.id, name: "Baju")
    entry = log!("category.created", category)

    assert_not_includes AuditLog.for_object("Product", @product.id), entry
    assert_includes AuditLog.for_object("Category", category.id), entry
  end

  test "for_object on an order also finds the entries that only carry its order_id" do
    on_order  = log!("order.shipped", @order)
    on_pay    = log!("payment.confirmed", @payment, { "order_id" => @order.id })
    elsewhere = log!("order.shipped", @other)

    found = AuditLog.for_object("Order", @order.id)

    assert_includes found, on_order
    assert_includes found, on_pay
    assert_not_includes found, elsewhere
  end

  test "for_object on a payment finds only the payment itself, not the whole order" do
    on_order = log!("order.shipped", @order)
    on_pay   = log!("payment.confirmed", @payment, { "order_id" => @order.id })

    found = AuditLog.for_object("Payment", @payment.id)

    assert_includes found, on_pay
    assert_not_includes found, on_order
  end

  test "for_object on orders without a number finds entries written on orders only" do
    on_order = log!("order.shipped", @order)
    on_pay   = log!("payment.confirmed", @payment, { "order_id" => @order.id })

    found = AuditLog.for_object("Order")

    assert_includes found, on_order
    assert_not_includes found, on_pay
  end

  # ---- by_actor: name or email contains the text; entries by "the system" are never matched ----

  test "by_actor matches part of the name or part of the email, in any case" do
    by_rina = log!("payment.confirmed", @payment, as: @rina)
    by_dedi = log!("payment.rejected", @payment, as: @dedi)

    assert_equal [ by_rina ], AuditLog.by_actor("rina").to_a
    assert_equal [ by_rina ], AuditLog.by_actor("RINA ADMIN").to_a
    assert_equal [ by_dedi ], AuditLog.by_actor("gudang.test").to_a
  end

  test "by_actor never matches an entry made by the system" do
    system_entry = log!("payment.settled", @payment)    # no actor
    log!("payment.confirmed", @payment, as: @rina)

    assert_not_includes AuditLog.by_actor("a"), system_entry
  end

  test "by_actor treats % and _ as plain characters" do
    log!("payment.confirmed", @payment, as: @rina)

    assert_empty AuditLog.by_actor("%")
    assert_empty AuditLog.by_actor("_")
  end

  test "by_actor ignores spaces around the text" do
    entry = log!("payment.confirmed", @payment, as: @rina)

    assert_equal [ entry ], AuditLog.by_actor("  rina  ").to_a
  end

  # ---- created_from / created_to: whole days, in the app's time zone (Jakarta) ----

  def log_at(time)
    travel_to(time) { log!("payment.confirmed", @payment) }
  end

  test "created_from includes the whole first day" do
    before = log_at(Time.zone.local(2026, 12, 19, 23, 59, 59))
    start  = log_at(Time.zone.local(2026, 12, 20, 0, 0, 0))

    found = AuditLog.created_from(Date.new(2026, 12, 20))

    assert_includes found, start
    assert_not_includes found, before
  end

  test "created_to includes the whole last day" do
    late  = log_at(Time.zone.local(2026, 12, 20, 23, 59, 59))
    after = log_at(Time.zone.local(2026, 12, 21, 0, 0, 0))

    found = AuditLog.created_to(Date.new(2026, 12, 20))

    assert_includes found, late
    assert_not_includes found, after
  end

  test "the two date scopes can be combined into a range" do
    a = log_at(Time.zone.local(2026, 12, 18, 10))
    b = log_at(Time.zone.local(2026, 12, 20, 10))
    c = log_at(Time.zone.local(2026, 12, 22, 10))

    found = AuditLog.created_from(Date.new(2026, 12, 19)).created_to(Date.new(2026, 12, 21))

    assert_equal [ b ], found.to_a
    assert_not_includes found, a
    assert_not_includes found, c
  end
end
