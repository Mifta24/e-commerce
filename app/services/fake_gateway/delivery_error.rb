# The callback receiver replied with something other than 2xx, so the delivery needs to be retried.
class FakeGateway::DeliveryError < StandardError
end
