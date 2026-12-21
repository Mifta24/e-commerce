require "test_helper"

# Every decision an admin makes on a return request must leave an audit entry: who decided, what, and the note
# the customer was given. The entry is written in the same transaction as the decision.
class ReturnRequestAuditTest < ActiveJob::TestCase
  setup do
    @admin   = User.create!(name: "Admin Rina", email_address: "admin@example.com", password: "password", role: :admin)
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_delivered_order(user: @user, product: @product)
    Current.session = @admin.sessions.create!
  end

  teardown { Current.reset }

  def entry(action) = AuditLog.where(action: action).sole

  # --- the five decisions ---------------------------------------------------------------------------

  test "approve writes return.approved, naming the admin, the request and the order" do
    request = create_return_request(@order)

    assert_difference -> { AuditLog.where(action: "return.approved").count }, 1 do
      assert request.approve(admin_note: "Silakan kirim balik")
    end

    log = entry("return.approved")
    assert_equal @admin, log.actor
    assert_equal request, log.auditable
    assert_equal @order.id, log.details["order_id"]
    assert_equal @user.id, log.details["user_id"]
    assert_equal "Silakan kirim balik", log.details["note"]
  end

  test "reject writes return.rejected with the reason given to the customer" do
    request = create_return_request(@order)

    assert request.reject(admin_note: "Di luar masa retur")

    log = entry("return.rejected")
    assert_equal @admin, log.actor
    assert_equal request, log.auditable
    assert_equal "Di luar masa retur", log.details["note"]
  end

  test "accept writes return.accepted AND the refund request it causes, both by the admin" do
    request = create_return_request(@order, status: :shipped_back)

    assert request.accept(admin_note: "Barang layak"), request.errors.full_messages.to_sentence

    accepted = entry("return.accepted")
    assert_equal @admin, accepted.actor
    assert_equal request, accepted.auditable
    assert_equal "Barang layak", accepted.details["note"]

    refund = entry("refund.requested")
    assert_equal @admin, refund.actor
    assert_equal request.reload.refund, refund.auditable
  end

  test "reject_item writes return.item_rejected" do
    request = create_return_request(@order, status: :shipped_back)

    assert request.reject_item(admin_note: "Barang rusak karena pemakaian")

    log = entry("return.item_rejected")
    assert_equal @admin, log.actor
    assert_equal request, log.auditable
    assert_equal "Barang rusak karena pemakaian", log.details["note"]
  end

  test "mark_not_received writes return.not_received" do
    request = create_return_request(@order, status: :shipped_back)

    assert request.mark_not_received(admin_note: "Paket tidak sampai")

    log = entry("return.not_received")
    assert_equal @admin, log.actor
    assert_equal request, log.auditable
  end

  # --- what the entry must NOT contain ------------------------------------------------------------

  test "only the note the customer saw is recorded, not the staff-only internal note" do
    request = create_return_request(@order)

    request.approve(admin_note: "Silakan kirim balik", internal_note: "Pelanggan ini sering retur")

    assert_not_includes entry("return.approved").details.to_json, "sering retur"
  end

  # --- refused decisions write nothing ------------------------------------------------------------

  test "a decision that is refused writes nothing" do
    request = create_return_request(@order)

    assert_no_difference -> { AuditLog.count } do
      assert_not request.reject(admin_note: " ")                        # a reason is required
      assert_not request.accept(admin_note: "Layak")                    # cannot accept before it was shipped back
      assert_not request.reject_item(admin_note: "Rusak")               # same
      assert_not request.mark_not_received(admin_note: "Tidak sampai")  # same
    end
  end

  test "deciding the same request twice writes only one entry" do
    request = create_return_request(@order)

    assert_difference -> { AuditLog.where(action: "return.approved").count }, 1 do
      assert request.approve(admin_note: "Ya")
      assert_not request.approve(admin_note: "Ya lagi")
    end
  end

  test "accepting writes the audit entries once even though stock is given back" do
    request = create_return_request(@order, status: :shipped_back)

    assert_no_difference -> { AuditLog.where("action LIKE 'product.%'").count } do
      assert_changes -> { @product.reload.stock } do
        request.accept(admin_note: "Layak")
      end
    end
  end

  # --- no change without a log --------------------------------------------------------------------

  test "if the log cannot be written, the decision is rolled back" do
    request = create_return_request(@order)
    original = AuditLog.method(:record!)
    AuditLog.define_singleton_method(:record!) { |*| raise "disk full" }

    assert_raises(RuntimeError) { request.approve(admin_note: "Ya") }

    assert request.reload.requested?, "the request must not become approved without a log"
  ensure
    AuditLog.define_singleton_method(:record!, original)
  end

  test "if the log cannot be written, an accepted return gives no refund and no stock back" do
    request = create_return_request(@order, status: :shipped_back)
    original = AuditLog.method(:record!)
    AuditLog.define_singleton_method(:record!) { |*| raise "disk full" }

    assert_raises(RuntimeError) { request.accept(admin_note: "Layak") }

    assert request.reload.shipped_back?
    assert_equal 0, Refund.count
    assert_equal 3, @product.reload.stock
  ensure
    AuditLog.define_singleton_method(:record!, original)
  end
end
