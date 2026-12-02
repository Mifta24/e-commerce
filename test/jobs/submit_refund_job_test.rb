require "test_helper"

class SubmitRefundJobTest < ActiveJob::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = buat_pesanan(user: @user, produk: @produk, status: :canceled)
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @charge.pay!
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: @charge.external_id, paid_at: Time.current)
    @refund  = Refund.request!(payment: @payment, reason: "Pesanan dibatalkan")
  end

  test "memberi external_id pada refund dan meminta gateway mengirim callback refund.succeeded" do
    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob) do
      SubmitRefundJob.perform_now(@refund.id)
    end

    assert_match(/\Arf_/, @refund.reload.external_id)
    assert @refund.requested?, "hasil akhirnya baru diketahui dari callback"
  end

  test "diulang tidak mengirim permintaan kedua ke gateway" do
    SubmitRefundJob.perform_now(@refund.id)
    external_id = @refund.reload.external_id

    assert_no_enqueued_jobs only: FakeGateway::DeliverWebhookJob do
      SubmitRefundJob.perform_now(@refund.id)
    end
    assert_equal external_id, @refund.reload.external_id
  end

  test "refund yang sudah selesai tidak diproses lagi" do
    @refund.update!(status: :succeeded)

    assert_no_enqueued_jobs do
      SubmitRefundJob.perform_now(@refund.id)
    end
  end

  test "gateway menolak: dijadwalkan ulang dengan external_id yang sama" do
    @charge.update!(status: :unpaid) # tagihan belum dibayar di gateway -> refund ditolak

    SubmitRefundJob.perform_now(@refund.id)

    assert_enqueued_with(job: SubmitRefundJob)
    assert_match(/\Arf_/, @refund.reload.external_id)
  end
end
