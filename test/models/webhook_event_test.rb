require "test_helper"

class WebhookEventTest < ActiveSupport::TestCase
  def event(id: "evt_1", type: "payment.paid")
    Gateway::Event.new(event_id: id, type: type, payment_external_id: "ch_abc",
                       refund_external_id: nil, amount: 10_000, occurred_at: Time.current)
  end

  test "the first claim stores the event with its contents" do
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

  test "claiming the same event again returns nil and adds no row" do
    WebhookEvent.claim(provider: "fake", event: event, payload: "{}")

    assert_no_difference -> { WebhookEvent.count } do
      assert_nil WebhookEvent.claim(provider: "fake", event: event, payload: "{}")
    end
  end

  test "the same event id from a different provider counts as a different event" do
    WebhookEvent.claim(provider: "fake", event: event, payload: "{}")

    assert_not_nil WebhookEvent.claim(provider: "midtrans", event: event, payload: "{}")
  end

  test "a duplicate claim inside a transaction does not break that transaction" do
    WebhookEvent.transaction do
      WebhookEvent.claim(provider: "fake", event: event, payload: "{}")
      assert_nil WebhookEvent.claim(provider: "fake", event: event, payload: "{}")

      # if the PostgreSQL transaction is already 'aborted', the next line raises an error
      assert_equal 1, WebhookEvent.count
    end
  end

  test "finish! records the outcome and the finish time" do
    record = WebhookEvent.claim(provider: "fake", event: event, payload: "{}")

    record.finish!(:applied)

    assert record.reload.applied?
    assert_not_nil record.processed_at
  end
end
