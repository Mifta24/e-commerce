require "test_helper"

class FakeGateway::DeliverWebhookJobTest < ActiveJob::TestCase
  setup do
    @charge = FakeGateway::Charge.create!(amount: 10_000)
    @calls = []
    @original_transport = FakeGateway.transport
  end

  teardown do
    FakeGateway.transport = @original_transport
  end

  def reply_with(response_class)
    FakeGateway.transport = lambda do |url, body, headers|
      @calls << { url: url, body: body, headers: headers }
      response_class.new("1.1", "200", "x")
    end
  end

  test "sends a callback with a valid signature to webhook_url" do
    reply_with Net::HTTPOK

    FakeGateway::DeliverWebhookJob.perform_now(@charge.id, "payment.paid")

    assert_equal 1, @calls.size
    assert_equal Rails.configuration.x.gateway.webhook_url, @calls.first[:url]
    assert FakeGateway::Signature.verify!(@calls.first[:body], @calls.first[:headers]["X-Gateway-Signature"],
                                          secret: Rails.configuration.x.gateway.webhook_secret)
    assert_no_enqueued_jobs
  end

  test "a non-2xx response schedules a retry" do
    reply_with Net::HTTPInternalServerError

    FakeGateway::DeliverWebhookJob.perform_now(@charge.id, "payment.paid")

    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob)
  end

  test "a failed connection schedules a retry" do
    FakeGateway.transport = ->(_url, _body, _headers) { raise Errno::ECONNREFUSED }

    FakeGateway::DeliverWebhookJob.perform_now(@charge.id, "payment.paid")

    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob)
  end

  test "refund events carry the refund_id in the body" do
    reply_with Net::HTTPOK

    FakeGateway::DeliverWebhookJob.perform_now(@charge.id, "refund.succeeded", "rf_abc")

    body = JSON.parse(@calls.first[:body])
    assert_equal "refund.succeeded", body["type"]
    assert_equal "rf_abc", body.dig("data", "refund_id")
  end
end
