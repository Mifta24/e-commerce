require "test_helper"

class AuditLogTest < ActiveSupport::TestCase
  setup do
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
  end

  teardown { Current.reset } # forget who was "logged in", so it cannot leak into the next test

  test "record! stores who did it, on what, and the details" do
    Current.session = @admin.sessions.create!

    log = AuditLog.record!("payment.confirmed", @product, { "amount" => 10_000 })

    assert log.persisted?
    assert_equal @admin, log.actor
    assert_equal @product, log.auditable
    assert_equal "payment.confirmed", log.action
    assert_equal({ "amount" => 10_000 }, log.reload.details)
  end

  test "record! stores the IP address of the request that caused it" do
    Current.ip_address = "203.0.113.7"

    log = AuditLog.record!("payment.confirmed", @product)

    assert_equal "203.0.113.7", log.reload.ip_address
  end

  test "the actor can be given explicitly, for someone who is not signed in (password reset by token)" do
    log = AuditLog.record!("payment.confirmed", @product, {}, actor: @admin)

    assert_equal @admin, log.reload.actor
  end

  test "without a logged-in user the actor is empty (the system) and the row is still saved" do
    log = AuditLog.record!("payment.settled", @product)

    assert log.persisted?
    assert_nil log.actor
    assert_equal({}, log.details)
  end

  test "an action that is not in ACTIONS is rejected and nothing is saved" do
    assert_no_difference -> { AuditLog.count } do
      assert_raises(ActiveRecord::RecordInvalid) { AuditLog.record!("hapus.semua", @product) }
    end
  end

  test "a saved entry cannot be updated or destroyed" do
    log = AuditLog.record!("payment.confirmed", @product)

    assert_raises(ActiveRecord::ReadOnlyRecord) { log.update!(action: "payment.rejected") }
    assert_raises(ActiveRecord::ReadOnlyRecord) { log.destroy! }

    assert_equal "payment.confirmed", log.reload.action
    assert_equal 1, AuditLog.count
  end

  test "the actor can be deleted without deleting the history (the actor becomes empty)" do
    Current.session = @admin.sessions.create!
    log = AuditLog.record!("payment.confirmed", @product)
    Current.reset

    @admin.destroy!

    assert_nil log.reload.actor_id
    assert_equal "payment.confirmed", log.action
  end
end
