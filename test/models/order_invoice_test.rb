require "test_helper"

class OrderInvoiceTest < ActiveSupport::TestCase
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
  end

  test "pesanan baru langsung punya nomor invoice walau belum dibayar" do
    assert @order.pending?
    assert @order.invoiced?
    assert_match %r{\AINV/\d{8}/\d{6}\z}, @order.invoice_number
  end

  test "format nomor invoice: tanggal pesanan dibuat (zona Jakarta) dan id pesanan" do
    pesanan = nil
    travel_to Time.zone.local(2026, 12, 2, 10, 0) do
      pesanan = buat_pesanan(user: @user, produk: @produk, status: :pending)
    end

    assert_equal format("INV/20261202/%06d", pesanan.id), pesanan.invoice_number
  end

  test "tanggal di nomor invoice memakai zona Jakarta, bukan UTC" do
    pesanan = nil
    # 00:30 WIB tanggal 3 = 17:30 UTC tanggal 2
    travel_to Time.zone.local(2026, 12, 3, 0, 30) do
      pesanan = buat_pesanan(user: @user, produk: @produk, status: :pending)
    end

    assert_equal format("INV/20261203/%06d", pesanan.id), pesanan.invoice_number
  end

  test "nomor invoice tidak berubah saat pesanan dibayar, dikirim, dan selesai" do
    nomor = @order.invoice_number

    travel_to 3.days.from_now do
      @order.update!(status: :paid)
      @order.update!(status: :shipped, courier: "JNE", tracking_number: "JNE123")
      @order.update!(status: :completed)
    end

    assert_equal nomor, @order.reload.invoice_number
  end

  test "payment confirm! (admin) tidak mengubah nomor invoice" do
    nomor = @order.invoice_number
    payment = @order.payments.create!(channel: :manual, status: :submitted, amount: 10_000,
                                      sender_name: "Budi", sender_bank: "BCA",
                                      proof: { io: StringIO.new("x"), filename: "a.png", content_type: "image/png" })

    payment.confirm!

    assert @order.reload.paid?
    assert_equal nomor, @order.invoice_number
  end

  test "payment settle! (gateway) tidak mengubah nomor invoice" do
    nomor = @order.invoice_number
    payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                      external_id: "ch_#{SecureRandom.hex(4)}")

    payment.settle!

    assert @order.reload.paid?
    assert_equal nomor, @order.invoice_number
  end

  test "nomor invoice tetap ada setelah pesanan dibatalkan, sebelum maupun sesudah dibayar" do
    nomor_belum_bayar = @order.invoice_number
    @order.cancel
    assert @order.reload.canceled?
    assert_equal nomor_belum_bayar, @order.invoice_number

    sudah_bayar = buat_pesanan(user: @user, produk: @produk, status: :pending)
    nomor_sudah_bayar = sudah_bayar.invoice_number
    sudah_bayar.update!(status: :paid)
    sudah_bayar.cancel
    assert_equal nomor_sudah_bayar, sudah_bayar.reload.invoice_number
  end

  test "pesanan yang langsung dibuat dengan status paid juga punya nomor invoice" do
    pesanan = buat_pesanan(user: @user, produk: @produk, status: :paid)

    assert pesanan.invoiced?
    assert_equal format("INV/%s/%06d", Time.current.strftime("%Y%m%d"), pesanan.id), pesanan.invoice_number
  end

  test "nomor invoice harus unik" do
    lain = buat_pesanan(user: @user, produk: @produk, status: :pending)
    lain.invoice_number = @order.invoice_number

    assert_not lain.valid?
    assert lain.errors.of_kind?(:invoice_number, :taken)
  end

  test "dua pesanan mendapat nomor yang berbeda" do
    lain = buat_pesanan(user: @user, produk: @produk, status: :pending)

    assert_not_equal @order.invoice_number, lain.invoice_number
  end
end
