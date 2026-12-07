module OrderTestHelper
  # creates an order with one product; the status can be set (default completed)
  def create_order(user:, product:, status: :completed)
    order = Order.create!(
      user: user, status: status, total: product.price,
      recipient_name: "Budi", phone: "08123456789", street: "Jl. Mawar 1",
      city: "Bandung", province: "Jawa Barat", postal_code: "40111"
    )
    order.order_items.create!(product: product, product_name: product.name,
                              quantity: 1, unit_price: product.price)
    order
  end

  # completed and paid (confirmed payment) order that was completed at a given time.
  # The default user and product come from the calling test's @user and @product.
  def create_completed_order(user: @user, product: @product, completed_at: 1.day.ago)
    order = create_order(user: user, product: product, status: :completed)
    order.update!(completed_at: completed_at)
    order.payments.create!(channel: :gateway, status: :confirmed, amount: product.price,
                           external_id: "ch_#{SecureRandom.hex(4)}", paid_at: completed_at)
    order
  end

  # valid return request with one PNG photo; the final status can be set
  def create_return_request(order, status: :requested)
    return_request = ReturnRequest.new(order: order, user: order.user, reason: "Barang rusak")
    return_request.photos.attach(io: StringIO.new("x"), filename: "a.png", content_type: "image/png", identify: false)
    return_request.save!
    return_request.update_columns(status: ReturnRequest.statuses[status])
    return_request
  end

  # refund for the order's confirmed payment, with a settable status
  def create_refund(order, status: :requested)
    payment = order.payments.confirmed.first or raise "order has no confirmed payment"
    Refund.request!(payment: payment, reason: "Uji").tap { |refund| refund.update!(status: status) unless status == :requested }
  end

  # approved return request whose return-shipping tracking number is filled in (status shipped_back)
  def create_shipped_back_return(order, courier: "SiCepat", tracking: "SCP12345")
    create_return_request(order).tap do |return_request|
      return_request.approve
      return_request.ship_back(courier: courier, tracking_number: tracking)
    end
  end
end
