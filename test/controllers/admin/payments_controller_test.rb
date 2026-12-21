require "test_helper"

class Admin::PaymentsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order = create_order(user: @buyer, product: product, status: :pending)
    @payment = @order.payments.create!(
      channel: :manual, status: :submitted, amount: @order.total,
      sender_name: "Budi", sender_bank: "BCA", proof: uploaded_photo
    )
  end

  test "confirming a payment writes an audit entry naming the admin" do
    sign_in_as @admin

    assert_difference -> { AuditLog.count }, 1 do
      patch confirm_admin_payment_path(@payment)
    end

    log = AuditLog.last
    assert_equal "payment.confirmed", log.action
    assert_equal @admin, log.actor
    assert_equal @payment, log.auditable
    assert_equal @payment.amount, log.details["amount"]
    assert_equal @order.id, log.details["order_id"]
  end

  test "rejecting a payment writes an audit entry with the reason" do
    sign_in_as @admin

    assert_difference -> { AuditLog.count }, 1 do
      patch reject_admin_payment_path(@payment), params: { note: "Bukti tidak sesuai" }
    end

    log = AuditLog.last
    assert_equal "payment.rejected", log.action
    assert_equal @admin, log.actor
    assert_equal "Bukti tidak sesuai", log.details["reason"]
  end

  test "an action that changes nothing writes no audit entry" do
    sign_in_as @admin
    patch confirm_admin_payment_path(@payment) # first time: works

    assert_no_difference -> { AuditLog.count } do
      patch confirm_admin_payment_path(@payment) # second time: already confirmed, nothing happens
      patch reject_admin_payment_path(@payment), params: { note: "Terlambat" } # cannot reject a confirmed payment
    end
  end

  test "a buyer who is refused writes no audit entry" do
    sign_in_as @buyer

    assert_no_difference -> { AuditLog.count } do
      patch confirm_admin_payment_path(@payment)
    end
  end

  test "a buyer cannot confirm or reject a transfer proof" do
    sign_in_as @buyer

    assert_no_enqueued_jobs(only: NotificationJob) do
      patch confirm_admin_payment_path(@payment)
      assert_redirected_to root_path

      patch reject_admin_payment_path(@payment), params: { note: "Bukti tidak sesuai" }
      assert_redirected_to root_path
    end

    assert @payment.reload.submitted?
    assert @order.reload.pending?
  end

  test "an admin can confirm a transfer proof once" do
    sign_in_as @admin

    assert_enqueued_jobs 1, only: NotificationJob do
      patch confirm_admin_payment_path(@payment)
      assert_redirected_to admin_order_path(@order)
      assert @payment.reload.confirmed?
      assert @order.reload.paid?

      reviewed_at = @payment.reviewed_at
      patch confirm_admin_payment_path(@payment)
      assert_redirected_to admin_order_path(@order)
      assert flash[:alert].present?
      assert_equal reviewed_at, @payment.reload.reviewed_at
    end
  end

  test "an admin can reject a transfer proof with a reason" do
    sign_in_as @admin

    assert_enqueued_with(job: NotificationJob, args: ["payment_rejected", @payment]) do
      patch reject_admin_payment_path(@payment), params: { note: "Bukti tidak sesuai" }
    end

    assert_redirected_to admin_order_path(@order)
    assert @payment.reload.rejected?
    assert_equal "Bukti tidak sesuai", @payment.note
    assert @order.reload.pending?
    assert @order.awaiting_payment?
  end

  test "an admin can confirm proof submitted before the deadline after it passes" do
    sign_in_as @admin

    travel_to(@order.payment_deadline + 1.minute) do
      patch confirm_admin_payment_path(@payment)
    end

    assert_redirected_to admin_order_path(@order)
    assert @payment.reload.confirmed?
    assert @order.reload.paid?
  end

  test "an admin cannot reject a transfer proof without a reason" do
    sign_in_as @admin

    assert_no_enqueued_jobs(only: NotificationJob) do
      patch reject_admin_payment_path(@payment), params: { note: " " }
    end

    assert_redirected_to admin_order_path(@order)
    assert_equal "Alasan penolakan wajib diisi.", flash[:alert]
    assert @payment.reload.submitted?
    assert @order.reload.pending?
  end
end
