require "test_helper"

class OrderInvoiceTest < ActiveSupport::TestCase
  setup do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order  = buat_pesanan(user: @user, produk: @produk, status: :pending)
  end

  test "pesanan pending belum punya nomor invoice" do
    assert_nil @order.invoice_number
    assert_not @order.invoiced?
  end

  test "nomor invoice diberikan saat pesanan jadi paid, formatnya tanggal dan id" do
    travel_to Time.zone.local(2026, 12, 2, 10, 0) do
      @order.update!(status: :paid)
    end

    assert @order.invoiced?
    assert_equal format("INV/20261202/%06d", @order.id), @order.invoice_number
  end

  test "nomor invoice tidak berubah ketika status berikutnya berganti" do
    travel_to Time.zone.local(2026, 12, 2, 10, 0) do
      @order.update!(status: :paid)
    end
    nomor = @order.invoice_number

    travel_to Time.zone.local(2026, 12, 5, 10, 0) do
      @order.update!(status: :shipped, courier: "JNE", tracking_number: "JNE123")
      @order.update!(status: :completed)
    end

    assert_equal nomor, @order.reload.invoice_number
  end

  test "nomor invoice tetap ada setelah pesanan paid dibatalkan" do
    @order.update!(status: :paid)
    nomor = @order.invoice_number

    @order.cancel

    assert @order.reload.canceled?
    assert_equal nomor, @order.invoice_number
  end

  test "pesanan yang dibatalkan sebelum dibayar tidak mendapat nomor invoice" do
    @order.cancel

    assert @order.reload.canceled?
    assert_nil @order.invoice_number
  end

  test "payment confirm! (admin) memberi nomor invoice" do
    payment = @order.payments.create!(channel: :manual, status: :submitted, amount: 10_000,
                                      sender_name: "Budi", sender_bank: "BCA",
                                      proof: { io: StringIO.new("x"), filename: "a.png", content_type: "image/png" })

    payment.confirm!

    assert @order.reload.invoiced?
  end

  test "payment settle! (gateway) memberi nomor invoice" do
    payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                      external_id: "ch_#{SecureRandom.hex(4)}")

    payment.settle!

    assert @order.reload.invoiced?
  end

  test "nomor invoice harus unik" do
    @order.update!(status: :paid)
    lain = buat_pesanan(user: @user, produk: @produk, status: :pending)
    lain.invoice_number = @order.invoice_number

    assert_not lain.valid?
    assert lain.errors.of_kind?(:invoice_number, :taken)
  end

  test "dua pesanan paid mendapat nomor yang berbeda" do
    lain = buat_pesanan(user: @user, produk: @produk, status: :pending)

    @order.update!(status: :paid)
    lain.update!(status: :paid)

    assert_not_equal @order.invoice_number, lain.invoice_number
  end
end
