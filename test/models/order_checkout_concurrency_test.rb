require "test_helper"

class OrderCheckoutConcurrencyTest < ActiveSupport::TestCase
  # Both database connections need to see the checkout fixtures.
  self.use_transactional_tests = false

  setup do
    @buyer = User.create!(
      name: "Budi",
      email_address: "checkout-#{SecureRandom.hex(6)}@example.test",
      password: "password"
    )
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @cart = @buyer.create_cart!
    @cart.add_product(@product, 1)
    @address = @buyer.addresses.create!(
      recipient_name: "Budi", phone: "08123456789", street: "Jl. Mawar",
      city: "Bandung", province: "Jawa Barat", postal_code: "40111"
    )
  end

  teardown do
    @buyer&.orders&.destroy_all
    @buyer&.destroy!
    @product&.destroy!
  end

  test "two checkouts for the same cart create only one order" do
    ready = Queue.new
    start = Queue.new

    workers = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          buyer = User.find(@buyer.id)
          cart = Cart.find(@cart.id)
          address = Address.find(@address.id)
          ready.push(true)
          next unless start.pop

          Order.checkout(user: buyer, cart: cart, address: address)
        end
      end
    end

    begin
      2.times { assert ready.pop(timeout: 5), "Checkout worker did not become ready" }
      2.times { start.push(true) }
    ensure
      start.close
    end

    results = workers.map(&:value)

    assert_equal 1, results.count(&:persisted?)
    assert_includes results.find(&:new_record?).errors[:base], "Keranjang kamu masih kosong."
    assert_equal 1, @buyer.orders.count
    assert_equal 2, @product.reload.stock
    assert_empty @cart.cart_items.reload
  end
end
