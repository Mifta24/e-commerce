require "test_helper"

class Admin::RefundsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :canceled)
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: "ch_abc", paid_at: Time.current)
    @payment.update_columns(channel: Payment.channels[:manual]) # manual transfer: the admin handles the refund outside the app
    @refund  = Refund.request!(payment: @payment, reason: "Pesanan dibatalkan")
    @refund.submit_account(bank: "BCA", number: "0123456789", holder: "Budi Santoso") # the customer said where the money goes
    sign_in_as @admin
  end

  test "admin marks a manual refund as complete with a note" do
    patch complete_admin_refund_path(@refund), params: { note: "Transfer balik BCA 1 Des", account_number: "0123456789" }

    assert_redirected_to admin_order_path(@order)
    assert @refund.reload.succeeded?
    assert_equal "Transfer balik BCA 1 Des", @refund.note
    assert_not_nil @refund.processed_at
  end

  test "completing a manual refund writes refund.completed with the note, but never the bank account" do
    assert_difference -> { AuditLog.where(action: "refund.completed").count }, 1 do
      patch complete_admin_refund_path(@refund), params: { note: "Transfer balik BCA 1 Des", account_number: "0123456789" }
    end

    log = AuditLog.where(action: "refund.completed").sole
    assert_equal @admin, log.actor
    assert_equal @refund, log.auditable
    assert_equal "Transfer balik BCA 1 Des", log.details["note"]
    assert_equal @order.id, log.details["order_id"]
    assert_not_includes log.details.to_json, "0123456789", "the account number must not end up in the log"
  end

  test "a refused completion writes no audit entry" do
    assert_no_difference -> { AuditLog.where(action: "refund.completed").count } do
      patch complete_admin_refund_path(@refund), params: { note: " " }
      patch complete_admin_refund_path(@refund), params: { note: "ok", account_number: "999999" } # account changed
    end
  end

  test "marking complete without a note is rejected" do
    patch complete_admin_refund_path(@refund), params: { note: " " }

    assert_redirected_to admin_order_path(@order)
    assert flash[:alert].present?
    assert @refund.reload.requested?
  end

  test "a completed refund cannot be marked again" do
    @refund.update!(status: :succeeded)

    patch complete_admin_refund_path(@refund), params: { note: "lagi" }

    assert flash[:alert].present?
    assert_nil @refund.reload.note
  end

  test "admin retries a failed refund: a new refund is created and scheduled" do
    @refund.update!(status: :failed)
    @payment.update_columns(channel: Payment.channels[:gateway])

    assert_difference -> { Refund.count }, 1 do
      assert_enqueued_jobs 1, only: SubmitRefundJob do
        post retry_admin_refund_path(@refund)
      end
    end

    assert_redirected_to admin_order_path(@order)
    assert @payment.refunds.order(:id).last.requested?
  end

  test "a refund that has not failed cannot be retried" do
    assert_no_difference -> { Refund.count } do
      post retry_admin_refund_path(@refund)
    end

    assert flash[:alert].present?
  end

  test "retrying the same failed refund twice keeps one active refund" do
    @refund.update!(status: :failed)
    @payment.update_columns(channel: Payment.channels[:gateway])

    assert_difference -> { @payment.refunds.count }, 1 do
      2.times { post retry_admin_refund_path(@refund) }
    end

    assert_redirected_to admin_order_path(@order)
    assert @refund.reload.failed?
    assert_equal 1, @payment.refunds.requested.count
  end

  test "regular customer is not allowed access" do
    sign_out
    sign_in_as @user

    patch complete_admin_refund_path(@refund), params: { note: "curang" }

    assert_redirected_to root_path
    assert @refund.reload.requested?
  end

  # ---- destination account ----

  test "a manual refund cannot be completed before the customer fills in the account" do
    @refund.update_columns(account_bank: nil, account_number: nil, account_holder: nil)

    patch complete_admin_refund_path(@refund), params: { note: "Transfer balik", account_number: "" }

    assert_redirected_to admin_order_path(@order)
    assert_equal "Pelanggan belum mengisi rekening tujuan refund.", flash[:alert]
    assert @refund.reload.requested?
  end

  # The admin transferred to the account shown on the page; if the customer changed it meanwhile, stop.
  test "completing is refused when the account changed after the admin opened the page" do
    @refund.submit_account(bank: "BRI", number: "9876543210", holder: "Budi Santoso")

    patch complete_admin_refund_path(@refund), params: { note: "Transfer balik", account_number: "0123456789" }

    assert_match(/diubah pelanggan/, flash[:alert])
    assert @refund.reload.requested?
  end

  test "the order page shows the account and the complete form, carrying the account number shown" do
    get admin_order_path(@order)

    assert_select ".refund-account", text: /BCA.*0123456789.*Budi Santoso/m
    assert_select "form[action=?]", complete_admin_refund_path(@refund) do
      assert_select "input[type=hidden][name=account_number][value=?]", "0123456789"
    end
  end

  test "the order page says it waits for the account and hides the complete form" do
    @refund.update_columns(account_bank: nil, account_number: nil, account_holder: nil)

    get admin_order_path(@order)

    assert_select "body", text: /Menunggu pelanggan mengisi rekening tujuan refund/
    assert_select "form[action=?]", complete_admin_refund_path(@refund), count: 0
  end
end
