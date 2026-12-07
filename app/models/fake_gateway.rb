require "net/http" # used by FakeGateway.transport; not autoloaded in development

# A fake payment gateway for learning. It behaves like a real payment provider
# (Midtrans/Xendit): it has its own charges and sends signed callbacks to the store.
module FakeGateway
  def self.table_name_prefix = "fake_gateway_"

  # How the job sends HTTP. Exposed as an attribute so tests can replace it without a network.
  mattr_accessor :transport, default: ->(url, body, headers) { Net::HTTP.post(URI(url), body, headers) }
end
