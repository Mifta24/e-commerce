require "test_helper"

class FakeGateway::DeliverWebhookJobTest < ActiveJob::TestCase
  setup do
    @charge = FakeGateway::Charge.create!(amount: 10_000)
    @panggilan = []
    @transport_asli = FakeGateway.transport
  end

  teardown do
    FakeGateway.transport = @transport_asli
  end

  def balas_dengan(kelas_respons)
    FakeGateway.transport = lambda do |url, body, headers|
      @panggilan << { url: url, body: body, headers: headers }
      kelas_respons.new("1.1", "200", "x")
    end
  end

  test "mengirim callback bertanda tangan valid ke webhook_url" do
    balas_dengan Net::HTTPOK

    FakeGateway::DeliverWebhookJob.perform_now(@charge.id, "payment.paid")

    assert_equal 1, @panggilan.size
    assert_equal Rails.configuration.x.gateway.webhook_url, @panggilan.first[:url]
    assert FakeGateway::Signature.verify!(@panggilan.first[:body], @panggilan.first[:headers]["X-Gateway-Signature"],
                                          secret: Rails.configuration.x.gateway.webhook_secret)
    assert_no_enqueued_jobs
  end

  test "balasan bukan 2xx menjadwalkan percobaan ulang" do
    balas_dengan Net::HTTPInternalServerError

    FakeGateway::DeliverWebhookJob.perform_now(@charge.id, "payment.paid")

    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob)
  end

  test "koneksi gagal menjadwalkan percobaan ulang" do
    FakeGateway.transport = ->(_url, _body, _headers) { raise Errno::ECONNREFUSED }

    FakeGateway::DeliverWebhookJob.perform_now(@charge.id, "payment.paid")

    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob)
  end

  test "event refund membawa refund_id di body" do
    balas_dengan Net::HTTPOK

    FakeGateway::DeliverWebhookJob.perform_now(@charge.id, "refund.succeeded", "rf_abc")

    body = JSON.parse(@panggilan.first[:body])
    assert_equal "refund.succeeded", body["type"]
    assert_equal "rf_abc", body.dig("data", "refund_id")
  end
end
