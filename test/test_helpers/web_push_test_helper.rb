# Tests must never talk to a real push service (Google/Mozilla/Apple).
# Minitest 6 has no `stub`, so this helper swaps WebPush.payload_send for the length of a block.
#
#   capture_web_push { |calls| WebPushDeliveryJob.perform_now(sub, payload) }
#   calls.sole[:endpoint] # => what would have been sent
#
#   capture_web_push(raise_with: push_error(WebPush::ExpiredSubscription)) { ... }
#   capture_web_push(raise_with: ->(endpoint) { push_error(WebPush::ExpiredSubscription) if endpoint == dead }) { ... }
module WebPushTestHelper
  # Replaces WebPush.payload_send for the block; records each call's keyword args in `calls`.
  # raise_with: an exception, or a lambda(endpoint) -> exception/nil, to simulate a push service error.
  def capture_web_push(raise_with: nil)
    calls = []
    original = WebPush.method(:payload_send)
    WebPush.define_singleton_method(:payload_send) do |**args|
      calls << args
      error = raise_with.respond_to?(:call) ? raise_with.call(args[:endpoint]) : raise_with
      raise error if error
    end
    yield calls
    calls
  ensure
    WebPush.define_singleton_method(:payload_send, original)
  end

  # WebPush::ResponseError subclasses need (response, host); only response.body is read.
  def push_error(klass)
    klass.new(Struct.new(:body).new(""), "push.example")
  end
end
