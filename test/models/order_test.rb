require "test_helper"

class OrderTest < ActiveSupport::TestCase
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
  end

  # pembayaran gateway yang sedang menunggu, lengkap dengan tagihannya di gateway tiruan
  def buat_tagihan_waiting
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id, pay_url: "/fake_gateway/charges/#{@charge.external_id}")
  end

  test "cancel membatalkan pembayaran waiting dan tagihannya di gateway" do
    buat_tagihan_waiting

    assert @order.cancel

    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.canceled?
  end

  test "cancel mengembalikan stok produk" do
    buat_tagihan_waiting

    @order.cancel

    assert_equal 4, @produk.reload.stock
  end

  test "cancel tetap berhasil walau gateway gagal membatalkan tagihan" do
    buat_tagihan_waiting
    gateway_mati = Class.new do
      def cancel_charge(*)
        raise Gateway::Error, "gateway mati"
      end
    end.new

    assert @order.cancel(gateway: gateway_mati)

    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.unpaid?, "tagihan di gateway tetap ada; ditangani lewat refund bila nanti dibayar"
  end

  test "cancel pesanan tanpa pembayaran gateway tidak memanggil gateway sama sekali" do
    gateway_tidak_boleh_dipanggil = Class.new do
      def cancel_charge(*)
        raise "tidak boleh dipanggil"
      end
    end.new

    assert @order.cancel(gateway: gateway_tidak_boleh_dipanggil)
    assert @order.reload.canceled?
  end

  test "cancelable_by_customer? benar untuk pesanan baru dan pesanan dengan pembayaran waiting" do
    assert @order.cancelable_by_customer?

    buat_tagihan_waiting
    assert @order.reload.cancelable_by_customer?
  end

  test "cancelable_by_customer? salah untuk pembayaran yang sedang diverifikasi admin dan pesanan yang sudah lunas" do
    buat_tagihan_waiting
    @payment.update_columns(status: Payment.statuses[:submitted]) # bukti transfer menunggu admin
    assert_not @order.reload.cancelable_by_customer?

    @payment.update_columns(status: Payment.statuses[:confirmed])
    @order.update!(status: :paid)
    assert_not @order.reload.cancelable_by_customer?
  end
end
