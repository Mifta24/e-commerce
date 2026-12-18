require "test_helper"

# Task 3, part C: every place in the app that must call Notifier for the NEW kinds.
# (order_created / order_shipped / payment_confirmed / payment_rejected are already covered by
#  order_events_test.rb + notifier_test.rb.)
#
# One file = one catalog of "event -> notification", so it is easy to see what triggers what.
# It is an IntegrationTest because two triggers live in controllers (we must POST like a browser);
# the others are model methods, which we simply call.
#
# How we check: assert_enqueued_with(job: NotificationJob, args: [kind, record]) { ... }
# only looks at jobs enqueued INSIDE the block, so jobs created during setup do not interfere.
# We never run the job here (notification_job_test.rb does that); we only check it was requested.
class NotificationTriggersTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
  end

  def png_upload(name = "bukti.png")
    Rack::Test::UploadedFile.new(StringIO.new(PNG), "image/png", original_filename: name)
  end

  def assert_notification_enqueued(kind, record, &block)
    assert_enqueued_with(job: NotificationJob, args: [ kind, record ], &block)
  end

  def assert_no_notification_enqueued(&block)
    assert_no_enqueued_jobs(only: NotificationJob, &block)
  end

  # === payment_submitted: the customer uploads a transfer proof (PaymentsController#create) ========

  test "uploading a transfer proof notifies the admins (payment_submitted)" do
    order = create_order(user: @user, product: @product, status: :pending)
    sign_in_as @user

    # We do not know the Payment yet (the request creates it), so we check the kind first
    # and compare the record afterwards.
    assert_enqueued_jobs 1, only: NotificationJob do
      post order_payments_path(order), params: { payment: { sender_name: "Budi", sender_bank: "BCA", proof: png_upload } }
    end

    job = enqueued_jobs.find { |enqueued| enqueued[:job] == NotificationJob }
    assert_equal "payment_submitted", job[:args][0]
    assert_equal order.payments.sole.to_global_id.to_s, job[:args][1]["_aj_globalid"]
  end

  # The admins also get an email, so a payment is checked quickly even when nobody has the site open.
  test "uploading a transfer proof also emails the admins" do
    order = create_order(user: @user, product: @product, status: :pending)
    sign_in_as @user

    assert_enqueued_jobs 1, only: ActionMailer::MailDeliveryJob do
      post order_payments_path(order), params: { payment: { sender_name: "Budi", sender_bank: "BCA", proof: png_upload } }
    end

    job = enqueued_jobs.find { |enqueued| enqueued[:job] == ActionMailer::MailDeliveryJob }
    assert_equal [ "AdminMailer", "payment_submitted" ], job[:args].first(2)
  end

  # A rejected upload (no sender name) creates no Payment: there is nothing for the admins to review.
  test "an invalid transfer proof notifies nobody" do
    order = create_order(user: @user, product: @product, status: :pending)
    sign_in_as @user

    assert_no_notification_enqueued do
      post order_payments_path(order), params: { payment: { sender_name: "", sender_bank: "BCA", proof: png_upload } }
    end
    assert_empty order.payments
  end

  # === return_submitted: the customer asks for a return (ReturnRequestsController#create) =========

  test "submitting a return request notifies the admins (return_submitted)" do
    order = create_delivered_order(user: @user, product: @product)
    sign_in_as @user

    assert_enqueued_jobs 1, only: NotificationJob do
      post order_return_request_path(order),
           params: { return_request: { reason: "Barang rusak", description: "Layar pecah", photos: [ png_upload ] } }
    end

    job = enqueued_jobs.find { |enqueued| enqueued[:job] == NotificationJob }
    assert_equal "return_submitted", job[:args][0]
    assert_equal order.return_requests.sole.to_global_id.to_s, job[:args][1]["_aj_globalid"]
  end

  test "an invalid return request (no photo) notifies nobody" do
    order = create_delivered_order(user: @user, product: @product)
    sign_in_as @user

    assert_no_notification_enqueued do
      post order_return_request_path(order), params: { return_request: { reason: "Barang rusak", photos: [] } }
    end
    assert_empty order.return_requests
  end

  # === admin decisions on a return request (ReturnRequest model methods) ==========================
  # Each one notifies the CUSTOMER, and only when the transition really happened.

  test "approve notifies return_approved" do
    return_request = create_return_request(create_completed_order(user: @user, product: @product))

    assert_notification_enqueued("return_approved", return_request) do
      assert return_request.approve
    end
  end

  # approve only works from "requested". A second click on an already approved request returns false.
  test "approve on an already approved request notifies nobody" do
    return_request = create_return_request(create_completed_order(user: @user, product: @product), status: :approved)

    assert_no_notification_enqueued do
      assert_not return_request.approve
    end
  end

  test "reject notifies return_rejected" do
    return_request = create_return_request(create_completed_order(user: @user, product: @product))

    assert_notification_enqueued("return_rejected", return_request) do
      assert return_request.reject(admin_note: "Foto tidak menunjukkan kerusakan")
    end
  end

  # reject without a note fails validation BEFORE the transition: no decision was made.
  test "reject without a note notifies nobody" do
    return_request = create_return_request(create_completed_order(user: @user, product: @product))

    assert_no_notification_enqueued do
      assert_not return_request.reject(admin_note: "")
    end
  end

  test "accept notifies return_accepted" do
    return_request = create_shipped_back_return(create_completed_order(user: @user, product: @product))

    assert_notification_enqueued("return_accepted", return_request) do
      assert return_request.accept(admin_note: "Barang diterima utuh")
    end
  end

  test "reject_item notifies return_item_rejected" do
    return_request = create_shipped_back_return(create_completed_order(user: @user, product: @product))

    assert_notification_enqueued("return_item_rejected", return_request) do
      assert return_request.reject_item(admin_note: "Segel rusak")
    end
  end

  test "mark_not_received notifies return_not_received" do
    return_request = create_shipped_back_return(create_completed_order(user: @user, product: @product))

    assert_notification_enqueued("return_not_received", return_request) do
      assert return_request.mark_not_received(admin_note: "Paket tidak sampai")
    end
  end

  # The inspection decisions need a note too; without it nothing happens and nobody is notified.
  test "an inspection decision without a note notifies nobody" do
    return_request = create_shipped_back_return(create_completed_order(user: @user, product: @product))

    assert_no_notification_enqueued do
      assert_not return_request.accept(admin_note: "")
      assert_not return_request.reject_item(admin_note: "")
      assert_not return_request.mark_not_received(admin_note: "")
    end
  end

  # === refund_account_needed / refund_account_submitted: a manual refund needs the customer's account ==

  def manual_paid_order
    order = create_completed_order(user: @user, product: @product)
    order.payments.confirmed.sole.update_columns(channel: Payment.channels[:manual], sender_name: "Budi", sender_bank: "BCA")
    order
  end

  test "a new manual refund asks the customer for an account (refund_account_needed)" do
    payment = manual_paid_order.payments.confirmed.sole

    assert_enqueued_jobs 1, only: NotificationJob do
      Refund.request!(payment: payment, reason: "Pesanan dibatalkan")
    end
    assert_enqueued_with(job: NotificationJob, args: [ "refund_account_needed", payment.refunds.sole ])
  end

  test "a gateway refund, or asking for the same refund again, does not ask for an account" do
    payment = create_completed_order(user: @user, product: @product).payments.confirmed.sole
    assert_no_notification_enqueued { Refund.request!(payment: payment, reason: "x") }

    manual_payment = manual_paid_order.payments.confirmed.sole
    Refund.request!(payment: manual_payment, reason: "x")
    assert_no_notification_enqueued { Refund.request!(payment: manual_payment, reason: "x") }
  end

  test "the customer filling in the account notifies the admins (refund_account_submitted)" do
    order  = manual_paid_order
    refund = create_refund(order)
    sign_in_as @user

    assert_notification_enqueued("refund_account_submitted", refund) do
      patch order_refund_account_path(order, refund),
            params: { account_bank: "BCA", account_number: "0123456789", account_holder: "Budi" }
    end
  end

  test "an invalid account notifies nobody" do
    order  = manual_paid_order
    refund = create_refund(order)
    sign_in_as @user

    assert_no_notification_enqueued do
      patch order_refund_account_path(order, refund),
            params: { account_bank: "BCA", account_number: "12", account_holder: "Budi" }
    end
  end

  # === refund_succeeded: two different places can finish a refund ================================

  # 1) Manual transfer: the admin transfers the money back and clicks "complete" (Admin::RefundsController).
  test "an admin completing a manual refund notifies refund_succeeded" do
    refund = create_refund(create_completed_order(user: @user, product: @product))
    sign_in_as @admin

    assert_notification_enqueued("refund_succeeded", refund) do
      patch complete_admin_refund_path(refund), params: { note: "Transfer balik BCA 1 Des" }
    end
    assert refund.reload.succeeded?
  end

  test "completing a refund without a note notifies nobody" do
    refund = create_refund(create_completed_order(user: @user, product: @product))
    sign_in_as @admin

    assert_no_notification_enqueued do
      patch complete_admin_refund_path(refund), params: { note: " " }
    end
    assert refund.reload.requested?
  end

  # 2) Payment gateway: the gateway reports the refund by webhook (PaymentEventProcessor.settle_refund).
  def refund_event(type)
    Gateway::Event.new(event_id: "evt_#{SecureRandom.hex(4)}", type: type, payment_external_id: nil,
                       refund_external_id: "rf_abc", amount: nil, occurred_at: Time.current)
  end

  def gateway_refund
    create_refund(create_completed_order(user: @user, product: @product)).tap { |refund| refund.update!(external_id: "rf_abc") }
  end

  test "a refund.succeeded webhook notifies refund_succeeded" do
    refund = gateway_refund

    assert_notification_enqueued("refund_succeeded", refund) do
      assert_equal :applied, PaymentEventProcessor.call(refund_event("refund.succeeded"))
    end
  end

  # A FAILED refund is not good news: only "succeeded" notifies (the design table has no refund_failed).
  test "a refund.failed webhook notifies nobody" do
    gateway_refund

    assert_no_notification_enqueued do
      assert_equal :applied, PaymentEventProcessor.call(refund_event("refund.failed"))
    end
  end

  # Gateways resend webhooks. The second "succeeded" is ignored, so it must not notify again.
  test "a repeated refund.succeeded webhook does not notify again" do
    gateway_refund
    PaymentEventProcessor.call(refund_event("refund.succeeded"))

    assert_no_notification_enqueued do
      assert_equal :ignored, PaymentEventProcessor.call(refund_event("refund.succeeded"))
    end
  end
end
