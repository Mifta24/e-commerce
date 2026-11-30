# Penerima callback membalas selain 2xx, jadi pengiriman perlu diulang.
class FakeGateway::DeliveryError < StandardError
end
