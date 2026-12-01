require "test_helper"

class WebhookEventTest < ActiveSupport::TestCase
  def event(id: "evt_1", type: "payment.paid")
    Gateway::Event.new(event_id: id, type: type, payment_external_id: "ch_abc",
                       refund_external_id: nil, occurred_at: Time.current)
  end

  test "claim pertama menyimpan event beserta isinya" do
    record = WebhookEvent.claim(provider: "fake", event: event, payload: '{"a":1}')

    assert_instance_of WebhookEvent, record
    assert record.persisted?
    assert_equal "fake", record.provider
    assert_equal "evt_1", record.event_id
    assert_equal "payment.paid", record.event_type
    assert_equal "ch_abc", record.payment_external_id
    assert_equal '{"a":1}', record.payload
    assert_nil record.outcome
    assert_nil record.processed_at
  end

  test "claim untuk event yang sama mengembalikan nil dan tidak menambah baris" do
    WebhookEvent.claim(provider: "fake", event: event, payload: "{}")

    assert_no_difference -> { WebhookEvent.count } do
      assert_nil WebhookEvent.claim(provider: "fake", event: event, payload: "{}")
    end
  end

  test "event id sama dari provider berbeda dianggap event berbeda" do
    WebhookEvent.claim(provider: "fake", event: event, payload: "{}")

    assert_not_nil WebhookEvent.claim(provider: "midtrans", event: event, payload: "{}")
  end

  test "claim duplikat di dalam transaksi tidak membuat transaksi itu rusak" do
    WebhookEvent.transaction do
      WebhookEvent.claim(provider: "fake", event: event, payload: "{}")
      assert_nil WebhookEvent.claim(provider: "fake", event: event, payload: "{}")

      # kalau transaksi PostgreSQL terlanjur 'aborted', baris berikut melempar error
      assert_equal 1, WebhookEvent.count
    end
  end

  test "finish! mencatat hasil dan waktu selesai" do
    record = WebhookEvent.claim(provider: "fake", event: event, payload: "{}")

    record.finish!(:applied)

    assert record.reload.applied?
    assert_not_nil record.processed_at
  end
end
