require "test_helper"

class RefundTest < ActiveSupport::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = buat_pesanan(user: @user, produk: @produk, status: :paid)
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: "ch_abc", paid_at: Time.current)
  end

  test "request! membuat refund requested sebesar pembayaran" do
    refund = Refund.request!(payment: @payment, reason: "Pesanan dibatalkan")

    assert refund.persisted?
    assert refund.requested?
    assert_equal 10_000, refund.amount
    assert_equal @order, refund.order
    assert_equal @payment, refund.payment
    assert_equal "Pesanan dibatalkan", refund.reason
  end

  test "request! dua kali untuk pembayaran yang sama mengembalikan refund yang sama" do
    pertama = Refund.request!(payment: @payment, reason: "a")

    assert_no_difference -> { Refund.count } do
      assert_equal pertama, Refund.request!(payment: @payment, reason: "b")
    end
  end

  test "request! setelah refund sebelumnya failed membuat refund baru" do
    pertama = Refund.request!(payment: @payment, reason: "a")
    pertama.update!(status: :failed)

    kedua = Refund.request!(payment: @payment, reason: "ulang")

    assert_not_equal pertama, kedua
    assert kedua.requested?
    assert_equal 2, @payment.refunds.count
  end

  test "request! menolak pembayaran yang belum confirmed" do
    pesanan_lain = buat_pesanan(user: @user, produk: @produk, status: :pending)
    belum = pesanan_lain.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_lain")

    assert_raises(ArgumentError) { Refund.request!(payment: belum, reason: "x") }
  end

  test "database menolak dua refund aktif untuk satu pembayaran" do
    Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :requested, reason: "a")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :succeeded, reason: "b")
    end
  end

  test "database mengizinkan banyak refund failed untuk satu pembayaran" do
    assert_nothing_raised do
      2.times { Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :failed, reason: "x") }
    end
  end

  test "external_id refund unik bila terisi" do
    Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :failed, reason: "a", external_id: "rf_1")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :failed, reason: "b", external_id: "rf_1")
    end
  end
end
