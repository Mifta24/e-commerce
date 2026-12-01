require "test_helper"

class Admin::RefundsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = buat_pesanan(user: @user, produk: @produk, status: :canceled)
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: "ch_abc", paid_at: Time.current)
    @payment.update_columns(channel: Payment.channels[:manual]) # transfer manual: refund dikerjakan admin di luar aplikasi
    @refund  = Refund.request!(payment: @payment, reason: "Pesanan dibatalkan")
    sign_in_as @admin
  end

  test "admin menandai refund manual selesai dengan catatan" do
    patch complete_admin_refund_path(@refund), params: { note: "Transfer balik BCA 1 Des" }

    assert_redirected_to admin_order_path(@order)
    assert @refund.reload.succeeded?
    assert_equal "Transfer balik BCA 1 Des", @refund.note
    assert_not_nil @refund.processed_at
  end

  test "menandai selesai tanpa catatan ditolak" do
    patch complete_admin_refund_path(@refund), params: { note: " " }

    assert_redirected_to admin_order_path(@order)
    assert flash[:alert].present?
    assert @refund.reload.requested?
  end

  test "refund yang sudah selesai tidak bisa ditandai lagi" do
    @refund.update!(status: :succeeded)

    patch complete_admin_refund_path(@refund), params: { note: "lagi" }

    assert flash[:alert].present?
    assert_nil @refund.reload.note
  end

  test "admin mengulang refund yang gagal: refund baru dibuat dan dijadwalkan" do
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

  test "refund yang tidak gagal tidak bisa diulang" do
    assert_no_difference -> { Refund.count } do
      post retry_admin_refund_path(@refund)
    end

    assert flash[:alert].present?
  end

  test "pelanggan biasa tidak boleh mengakses" do
    sign_out
    sign_in_as @user

    patch complete_admin_refund_path(@refund), params: { note: "curang" }

    assert_redirected_to root_path
    assert @refund.reload.requested?
  end
end
