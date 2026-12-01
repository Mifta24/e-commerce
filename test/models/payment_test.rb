require "test_helper"

class PaymentTest < ActiveSupport::TestCase
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
  end

  test "pembayaran gateway valid tanpa bukti dan pengirim" do
    payment = Payment.new(order: @order, channel: :gateway, status: :waiting, amount: 10_000)
    assert payment.valid?
  end

  test "pembayaran manual tetap wajib bukti dan pengirim" do
    payment = Payment.new(order: @order, amount: 10_000)

    refute payment.valid?
    assert payment.errors.key?(:proof)
    assert payment.errors.key?(:sender_name)
  end

  test "settle! mengonfirmasi pembayaran dan melunasi pesanan" do
    payment = Payment.create!(order: @order, channel: :gateway, status: :waiting, amount: 10_000)

    payment.settle!

    payment.reload
    assert payment.confirmed?
    assert_not_nil payment.paid_at
    assert @order.reload.paid?
  end

  test "dua pembayaran waiting untuk satu pesanan ditolak database" do
    Payment.create!(order: @order, channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_a")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Payment.create!(order: @order, channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_b")
    end
  end

  test "external_id yang sama ditolak database, nil boleh berulang" do
    Payment.create!(order: @order, channel: :gateway, status: :failed, amount: 10_000, external_id: "ch_sama")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Payment.create!(order: @order, channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_sama")
    end

    assert_nothing_raised do
      Payment.create!(order: @order, channel: :gateway, status: :failed, amount: 10_000, external_id: nil)
      Payment.create!(order: @order, channel: :gateway, status: :failed, amount: 10_000, external_id: nil)
    end
  end

  test "start_gateway_payment! membuat pembayaran waiting lengkap dengan id dan url bayar" do
    payment = Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1")

    assert payment.persisted?
    assert payment.gateway?
    assert payment.waiting?
    assert_equal @order.total, payment.amount
    assert_match(/\Ach_/, payment.external_id)
    assert_equal "/fake_gateway/charges/#{payment.external_id}", payment.pay_url
  end

  test "start_gateway_payment! menandai pembayaran failed bila gateway gagal, lalu pesanan bisa dibayar lagi" do
    gateway_mati = Class.new do
      def create_charge(*, **)
        raise Gateway::Error, "gateway mati"
      end
    end.new

    assert_raises(Gateway::Error) do
      Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1", gateway: gateway_mati)
    end

    payment = @order.payments.last
    assert payment.failed?
    assert payment.failure_reason.present?
    assert @order.reload.awaiting_payment?
  end

  test "start_gateway_payment! menandai failed untuk error apa pun dari gateway dan tidak membocorkan pesannya" do
    gateway_error_jaringan = Class.new do
      def create_charge(*, **)
        raise Errno::ECONNREFUSED, "rahasia internal 10.0.0.5"
      end
    end.new

    error = assert_raises(Gateway::Error) do
      Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1", gateway: gateway_error_jaringan)
    end

    payment = @order.payments.last
    assert payment.failed?
    assert_not_includes error.message, "rahasia internal"
    assert_not_includes payment.failure_reason, "rahasia internal"
    assert @order.reload.awaiting_payment?
  end

  test "start_gateway_payment! menandai failed bila hasil dari gateway gagal disimpan" do
    Payment.create!(order: buat_pesanan(user: @user, produk: @produk, status: :pending),
                    channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_sudah_dipakai")

    gateway_id_kembar = Class.new do
      def create_charge(*, **)
        Gateway::Charge.new(external_id: "ch_sudah_dipakai", pay_url: "/fake_gateway/charges/ch_sudah_dipakai")
      end
    end.new

    assert_raises(Gateway::Error) do
      Payment.start_gateway_payment!(order: @order, return_url: "http://www.example.com/orders/1", gateway: gateway_id_kembar)
    end

    assert @order.payments.last.failed?
    assert @order.reload.awaiting_payment?
  end
end
