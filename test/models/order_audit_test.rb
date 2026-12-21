require "test_helper"

# Every order transition and every refund must leave an audit entry: who did it, on what, with which facts.
# The entry is written in the SAME transaction as the change, so there is never a change without a log.
class OrderAuditTest < ActiveJob::TestCase
  setup do
    @admin   = User.create!(name: "Admin Rina", email_address: "admin@example.com", password: "password", role: :admin)
    @buyer   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
  end

  teardown { Current.reset }

  def sign_in(user) = Current.session = user.sessions.create!

  def entry(action) = AuditLog.where(action: action).sole

  # --- shipping / delivering / completing -----------------------------------------------------

  test "shipping writes order.shipped with the courier and tracking number" do
    order = create_order(user: @buyer, product: @product, status: :paid)
    sign_in @admin

    assert_difference -> { AuditLog.count }, 1 do
      assert order.ship(courier: "JNE", tracking_number: "JNE123")
    end

    log = entry("order.shipped")
    assert_equal @admin, log.actor
    assert_equal order, log.auditable
    assert_equal "JNE", log.details["courier"]
    assert_equal "JNE123", log.details["tracking_number"]
    assert_equal order.id, log.details["order_id"]
  end

  test "a shipment that is refused writes nothing" do
    order = create_order(user: @buyer, product: @product, status: :paid)
    sign_in @admin

    assert_no_difference -> { AuditLog.count } do
      assert_not order.ship(courier: "JNE", tracking_number: "") # missing tracking number
      assert_not create_order(user: @buyer, product: @product, status: :pending).ship(courier: "JNE", tracking_number: "X1")
    end
  end

  test "delivering writes order.delivered, and only when the order really was shipped" do
    shipped = create_order(user: @buyer, product: @product, status: :shipped)
    paid    = create_order(user: @buyer, product: @product, status: :paid)
    sign_in @admin

    assert_difference -> { AuditLog.where(action: "order.delivered").count }, 1 do
      assert shipped.deliver
      assert_not paid.deliver
    end
    assert_equal shipped, entry("order.delivered").auditable
  end

  test "completing writes order.completed with the person who did it (admin or customer)" do
    by_admin    = create_order(user: @buyer, product: @product, status: :delivered)
    by_customer = create_order(user: @buyer, product: @product, status: :delivered)

    sign_in @admin
    assert by_admin.complete
    Current.reset
    sign_in @buyer
    assert by_customer.receive

    assert_equal [ @admin, @buyer ], AuditLog.where(action: "order.completed").order(:id).map(&:actor)
  end

  # --- canceling + refund requests --------------------------------------------------------------

  test "canceling a paid order writes order.canceled and refund.requested, both by the admin" do
    order = create_order(user: @buyer, product: @product, status: :paid)
    payment = order.payments.create!(channel: :gateway, status: :confirmed, amount: order.total,
                                     external_id: "ch_cancel", paid_at: Time.current)
    sign_in @admin

    assert order.cancel

    canceled = entry("order.canceled")
    assert_equal @admin, canceled.actor
    assert_equal "paid", canceled.details["from"]
    assert_equal 1, canceled.details["refunds"]

    requested = entry("refund.requested")
    assert_equal @admin, requested.actor
    assert_equal payment.refunds.sole, requested.auditable
    assert_equal order.total, requested.details["amount"]
    assert_equal order.id, requested.details["order_id"]
    assert_equal "Pesanan dibatalkan", requested.details["reason"]
  end

  test "canceling an order that cannot be canceled writes nothing" do
    order = create_order(user: @buyer, product: @product, status: :shipped)
    sign_in @admin

    assert_no_difference -> { AuditLog.count } do
      assert_not order.cancel
    end
  end

  test "an automatic cancel (no one logged in) is recorded as the system" do
    order = create_order(user: @buyer, product: @product, status: :pending)

    assert order.cancel

    assert_nil entry("order.canceled").actor
    assert_equal "pending", entry("order.canceled").details["from"]
  end

  test "asking twice for a refund of the same payment logs it only once" do
    order = create_order(user: @buyer, product: @product, status: :canceled)
    payment = order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                     external_id: "ch_twice", paid_at: Time.current)

    assert_difference -> { AuditLog.where(action: "refund.requested").count }, 1 do
      2.times { Refund.request!(payment: payment, reason: "Pesanan dibatalkan") }
    end
  end

  # --- no change without a log ------------------------------------------------------------------

  test "if writing the log fails, the change is rolled back" do
    order = create_order(user: @buyer, product: @product, status: :shipped)
    original = AuditLog.method(:record!) # keep the real method, so it can be put back afterwards
    AuditLog.define_singleton_method(:record!) { |*| raise "disk full" }

    assert_raises(RuntimeError) { order.deliver }

    assert order.reload.shipped?, "the order must not become delivered without a log"
  ensure
    AuditLog.define_singleton_method(:record!, original)
  end
end
