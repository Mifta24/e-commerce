require "test_helper"

class OrderInvoiceTest < ActiveSupport::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
  end

  test "a new order has an invoice number right away even before payment" do
    assert @order.pending?
    assert @order.invoiced?
    assert_match %r{\AINV/\d{8}/\d{6}\z}, @order.invoice_number
  end

  test "invoice number format: the order creation date (Jakarta time zone) and the order id" do
    order = nil
    travel_to Time.zone.local(2026, 12, 2, 10, 0) do
      order = create_order(user: @user, product: @product, status: :pending)
    end

    assert_equal format("INV/20261202/%06d", order.id), order.invoice_number
  end

  test "the date in the invoice number uses the Jakarta time zone, not UTC" do
    order = nil
    # 00:30 WIB on the 3rd = 17:30 UTC on the 2nd
    travel_to Time.zone.local(2026, 12, 3, 0, 30) do
      order = create_order(user: @user, product: @product, status: :pending)
    end

    assert_equal format("INV/20261203/%06d", order.id), order.invoice_number
  end

  test "the invoice number does not change when the order is paid, shipped, and completed" do
    number = @order.invoice_number

    travel_to 3.days.from_now do
      @order.update!(status: :paid)
      @order.update!(status: :shipped, courier: "JNE", tracking_number: "JNE123")
      @order.update!(status: :completed)
    end

    assert_equal number, @order.reload.invoice_number
  end

  test "payment confirm! (admin) does not change the invoice number" do
    number = @order.invoice_number
    payment = @order.payments.create!(channel: :manual, status: :submitted, amount: 10_000,
                                      sender_name: "Budi", sender_bank: "BCA",
                                      proof: { io: StringIO.new("x"), filename: "a.png", content_type: "image/png" })

    payment.confirm!

    assert @order.reload.paid?
    assert_equal number, @order.invoice_number
  end

  test "payment settle! (gateway) does not change the invoice number" do
    number = @order.invoice_number
    payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000,
                                      external_id: "ch_#{SecureRandom.hex(4)}")

    payment.settle!

    assert @order.reload.paid?
    assert_equal number, @order.invoice_number
  end

  test "the invoice number remains after the order is canceled, whether before or after payment" do
    unpaid_number = @order.invoice_number
    @order.cancel
    assert @order.reload.canceled?
    assert_equal unpaid_number, @order.invoice_number

    paid_order = create_order(user: @user, product: @product, status: :pending)
    paid_number = paid_order.invoice_number
    paid_order.update!(status: :paid)
    paid_order.cancel
    assert_equal paid_number, paid_order.reload.invoice_number
  end

  test "an order created directly with paid status also has an invoice number" do
    order = create_order(user: @user, product: @product, status: :paid)

    assert order.invoiced?
    assert_equal format("INV/%s/%06d", Time.current.strftime("%Y%m%d"), order.id), order.invoice_number
  end

  test "the invoice number must be unique" do
    other_order = create_order(user: @user, product: @product, status: :pending)
    other_order.invoice_number = @order.invoice_number

    assert_not other_order.valid?
    assert other_order.errors.of_kind?(:invoice_number, :taken)
  end

  test "two orders get different numbers" do
    other_order = create_order(user: @user, product: @product, status: :pending)

    assert_not_equal @order.invoice_number, other_order.invoice_number
  end
end
