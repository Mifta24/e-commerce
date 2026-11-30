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
end
