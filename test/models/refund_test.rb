require "test_helper"

class RefundTest < ActiveSupport::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :paid)
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: "ch_abc", paid_at: Time.current)
  end

  test "request! creates a requested refund for the payment amount" do
    refund = Refund.request!(payment: @payment, reason: "Pesanan dibatalkan")

    assert refund.persisted?
    assert refund.requested?
    assert_equal 10_000, refund.amount
    assert_equal @order, refund.order
    assert_equal @payment, refund.payment
    assert_equal "Pesanan dibatalkan", refund.reason
  end

  test "request! twice for the same payment returns the same refund" do
    first = Refund.request!(payment: @payment, reason: "a")

    assert_no_difference -> { Refund.count } do
      assert_equal first, Refund.request!(payment: @payment, reason: "b")
    end
  end

  test "request! after a previous failed refund creates a new refund" do
    first = Refund.request!(payment: @payment, reason: "a")
    first.update!(status: :failed)

    second = Refund.request!(payment: @payment, reason: "again")

    assert_not_equal first, second
    assert second.requested?
    assert_equal 2, @payment.refunds.count
  end

  test "request! rejects a payment that is not yet confirmed" do
    other_order = create_order(user: @user, product: @product, status: :pending)
    unconfirmed = other_order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_other")

    assert_raises(ArgumentError) { Refund.request!(payment: unconfirmed, reason: "x") }
  end

  test "the database rejects two active refunds for one payment" do
    Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :requested, reason: "a")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :succeeded, reason: "b")
    end
  end

  test "the database allows many failed refunds for one payment" do
    assert_nothing_raised do
      2.times { Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :failed, reason: "x") }
    end
  end

  test "refund external_id is unique when present" do
    Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :failed, reason: "a", external_id: "rf_1")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :failed, reason: "b", external_id: "rf_1")
    end
  end
end
