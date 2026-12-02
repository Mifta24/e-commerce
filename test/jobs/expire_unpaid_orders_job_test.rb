require "test_helper"

class ExpireUnpaidOrdersJobTest < ActiveJob::TestCase
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
    @charge = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id, pay_url: "/x")
  end

  test "pesanan lewat batas waktu dengan pembayaran waiting dibatalkan beserta tagihannya" do
    @order.update_columns(created_at: 3.days.ago)

    ExpireUnpaidOrdersJob.perform_now

    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.canceled?
  end

  test "pesanan yang belum lewat batas waktu tidak disentuh" do
    ExpireUnpaidOrdersJob.perform_now

    assert @order.reload.pending?
    assert @payment.reload.waiting?
  end

  test "pesanan lewat batas waktu yang bukti transfernya sedang diperiksa admin tidak dibatalkan" do
    @order.update_columns(created_at: 3.days.ago)
    @payment.update_columns(channel: Payment.channels[:manual], status: Payment.statuses[:submitted])

    ExpireUnpaidOrdersJob.perform_now

    assert @order.reload.pending?
  end
end
