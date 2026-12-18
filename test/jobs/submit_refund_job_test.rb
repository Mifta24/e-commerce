require "test_helper"

class SubmitRefundJobTest < ActiveJob::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :canceled)
    @charge  = FakeGateway::Charge.create!(amount: 10_000)
    @charge.pay!
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: @charge.external_id, paid_at: Time.current)
    @refund  = Refund.request!(payment: @payment, reason: "Pesanan dibatalkan")
  end

  test "assigns an external_id to the refund and asks the gateway to send a refund.succeeded callback" do
    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob) do
      SubmitRefundJob.perform_now(@refund.id)
    end

    assert_match(/\Arf_/, @refund.reload.external_id)
    assert @refund.requested?, "the final outcome is only known from the callback"
  end

  test "a repeat does not send a second request to the gateway" do
    SubmitRefundJob.perform_now(@refund.id)
    external_id = @refund.reload.external_id

    assert_no_enqueued_jobs only: FakeGateway::DeliverWebhookJob do
      SubmitRefundJob.perform_now(@refund.id)
    end
    assert_equal external_id, @refund.reload.external_id
  end

  test "a refund that is already finished is not processed again" do
    @refund.update!(status: :succeeded)

    assert_no_enqueued_jobs do
      SubmitRefundJob.perform_now(@refund.id)
    end
  end

  test "gateway rejects: rescheduled with the same external_id" do
    @charge.update!(status: :unpaid) # charge not paid at the gateway -> refund is rejected

    SubmitRefundJob.perform_now(@refund.id)

    assert_enqueued_with(job: SubmitRefundJob)
    external_id = @refund.reload.external_id
    assert_match(/\Arf_/, external_id)
    assert_nil @refund.submitted_at

    @charge.pay!

    assert_enqueued_jobs 1, only: FakeGateway::DeliverWebhookJob do
      SubmitRefundJob.perform_now(@refund.id)
    end

    assert_equal external_id, @refund.reload.external_id
    assert_not_nil @refund.submitted_at
  end
end
