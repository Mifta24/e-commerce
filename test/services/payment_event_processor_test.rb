require "test_helper"

class PaymentEventProcessorTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = buat_pesanan(user: @user, produk: @produk, status: :pending)
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id)
  end

  def event(type: "payment.paid", payment_external_id: @charge.external_id, refund_external_id: nil)
    Gateway::Event.new(event_id: "evt_x", type: type, payment_external_id: payment_external_id,
                       refund_external_id: refund_external_id, occurred_at: Time.current)
  end

  test "payment.paid untuk pembayaran waiting dan pesanan pending diterapkan" do
    assert_equal :applied, PaymentEventProcessor.call(event)

    assert @payment.reload.confirmed?
    assert_not_nil @payment.paid_at
    assert @order.reload.paid?
  end

  test "tipe event yang belum dikenal diabaikan dan tidak mengubah apa pun" do
    assert_equal :ignored, PaymentEventProcessor.call(event(type: "refund.succeeded"))

    assert @payment.reload.waiting?
    assert @order.reload.pending?
  end

  test "external_id yang tidak dikenal diabaikan" do
    assert_equal :ignored, PaymentEventProcessor.call(event(payment_external_id: "ch_tidakada"))

    assert @order.reload.pending?
  end

  test "pembayaran yang sudah confirmed diabaikan, tidak diproses dua kali" do
    @payment.settle!
    waktu_lunas = @payment.reload.paid_at

    assert_equal :ignored, PaymentEventProcessor.call(event)

    assert_equal waktu_lunas, @payment.reload.paid_at
  end

  # ---- mesin status (tahap 2) ----

  test "payment.failed untuk pembayaran waiting menandainya failed, pesanan tetap pending" do
    assert_equal :applied, PaymentEventProcessor.call(event(type: "payment.failed"))

    assert @payment.reload.failed?
    assert @payment.failure_reason.present?
    assert @order.reload.pending?
  end

  test "payment.expired untuk pembayaran waiting menandainya expired, pesanan tetap pending" do
    assert_equal :applied, PaymentEventProcessor.call(event(type: "payment.expired"))

    assert @payment.reload.expired?
    assert @order.reload.pending?
  end

  test "payment.failed dan payment.expired yang datang setelah lunas tidak memundurkan status" do
    @payment.settle!

    assert_equal :ignored, PaymentEventProcessor.call(event(type: "payment.failed"))
    assert_equal :ignored, PaymentEventProcessor.call(event(type: "payment.expired"))

    assert @payment.reload.confirmed?
    assert @order.reload.paid?
  end

  test "payment.failed dua kali: yang kedua diabaikan" do
    PaymentEventProcessor.call(event(type: "payment.failed"))

    assert_equal :ignored, PaymentEventProcessor.call(event(type: "payment.failed"))
  end

  test "payment.paid yang datang terlambat setelah failed tetap melunasi pesanan, karena uang benar-benar masuk" do
    PaymentEventProcessor.call(event(type: "payment.failed"))

    assert_equal :applied, PaymentEventProcessor.call(event(type: "payment.paid"))

    assert @payment.reload.confirmed?
    assert @order.reload.paid?
  end

  test "payment.paid yang datang terlambat setelah expired tetap melunasi pesanan" do
    PaymentEventProcessor.call(event(type: "payment.expired"))

    assert_equal :applied, PaymentEventProcessor.call(event(type: "payment.paid"))

    assert @order.reload.paid?
  end

  # ---- uang masuk yang tidak membayar pesanan (tahap 5) ----

  test "payment.paid untuk pesanan yang sudah dibatalkan dicatat confirmed dan direfund otomatis" do
    @order.cancel

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      assert_equal :applied, PaymentEventProcessor.call(event)
    end

    assert @payment.reload.confirmed?
    assert_not_nil @payment.paid_at
    assert @order.reload.canceled?, "pesanan tidak dihidupkan lagi"
    refund = @payment.refunds.last
    assert refund.requested?
    assert_equal 10_000, refund.amount
  end

  test "payment.paid ulang untuk pembayaran yang sudah confirmed tidak membuat refund" do
    @order.cancel
    PaymentEventProcessor.call(event)

    assert_no_difference -> { Refund.count } do
      assert_equal :ignored, PaymentEventProcessor.call(event)
    end
  end

  test "payment.paid untuk tagihan yang tidak dikenal tidak membuat refund" do
    assert_equal :ignored, PaymentEventProcessor.call(event(payment_external_id: "ch_tidakada"))
    assert_equal 0, Refund.count
  end

  # ---- hasil refund dari gateway ----

  def refund_requested
    @order.cancel
    PaymentEventProcessor.call(event) # uang masuk terlambat -> refund otomatis
    @refund = @payment.reload.refunds.last
    @refund.update!(external_id: "rf_abc")
    @refund
  end

  test "refund.succeeded menandai refund requested menjadi succeeded" do
    refund_requested

    assert_equal :applied, PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc"))

    assert @refund.reload.succeeded?
    assert_not_nil @refund.processed_at
  end

  test "refund.failed menandai refund requested menjadi failed" do
    refund_requested

    assert_equal :applied, PaymentEventProcessor.call(event(type: "refund.failed", refund_external_id: "rf_abc"))

    assert @refund.reload.failed?
  end

  test "refund.failed yang datang setelah succeeded tidak memundurkan refund" do
    refund_requested
    PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc"))

    assert_equal :ignored, PaymentEventProcessor.call(event(type: "refund.failed", refund_external_id: "rf_abc"))

    assert @refund.reload.succeeded?
  end

  test "refund.succeeded dua kali: yang kedua diabaikan" do
    refund_requested
    PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc"))

    assert_equal :ignored, PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_abc"))
  end

  test "event refund untuk refund yang tidak dikenal diabaikan" do
    assert_equal :ignored, PaymentEventProcessor.call(event(type: "refund.succeeded", refund_external_id: "rf_tidakada"))
  end
end
