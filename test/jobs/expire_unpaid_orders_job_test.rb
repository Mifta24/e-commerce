require "test_helper"

class ExpireUnpaidOrdersJobTest < ActiveJob::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                       external_id: @charge.external_id, pay_url: "/x")
  end

  test "an order past the time limit with a waiting payment is canceled along with its charge" do
    @order.update_columns(created_at: 3.days.ago)

    ExpireUnpaidOrdersJob.perform_now

    assert @order.reload.canceled?
    assert @payment.reload.canceled?
    assert @charge.reload.canceled?
  end

  test "an order not yet past the time limit is not touched" do
    ExpireUnpaidOrdersJob.perform_now

    assert @order.reload.pending?
    assert @payment.reload.waiting?
  end

  test "an order past the time limit whose transfer proof is being reviewed by an admin is not canceled" do
    @order.update_columns(created_at: 3.days.ago)
    @payment.update_columns(channel: Payment.channels[:manual], status: Payment.statuses[:submitted])

    ExpireUnpaidOrdersJob.perform_now

    assert @order.reload.pending?
  end
end
