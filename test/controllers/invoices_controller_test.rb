require "test_helper"

class InvoicesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user       = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other_user = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @product    = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order      = create_order(user: @user, product: @product, status: :pending)
    sign_in_as @user
  end

  # turns the order into paid with a confirmed gateway payment
  def mark_paid(order)
    order.payments.create!(channel: :gateway, status: :confirmed, amount: order.total,
                             external_id: "ch_#{SecureRandom.hex(4)}", paid_at: Time.current)
    order.update!(status: :paid)
  end

  test "invoice of an unpaid order can be opened and is labeled Belum dibayar" do
    get order_invoice_path(@order)

    assert_response :success
    assert_select "h1", text: "INVOICE"
    assert_includes response.body, @order.invoice_number
    assert_select "td", text: "Produk A"
    assert_select "th", text: /Rp10\.000/
    assert_includes response.body, "Belum dibayar"
    assert_not_includes response.body, "Lunas"
  end

  test "invoice of an unpaid order shows the payment deadline" do
    get order_invoice_path(@order)

    assert_includes response.body, @order.payment_deadline.strftime("%d-%m-%Y")
  end

  test "invoice of an unpaid order does not show the payment method" do
    get order_invoice_path(@order)

    assert_not_includes response.body, "Metode pembayaran"
  end

  test "invoice of a paid order is labeled Lunas and shows the payment method" do
    mark_paid(@order)

    get order_invoice_path(@order)

    assert_response :success
    assert_includes response.body, "Lunas"
    assert_not_includes response.body, "Belum dibayar"
    assert_select "strong", text: "Pembayaran online"
  end

  test "invoice number on the page is the same before and after payment" do
    get order_invoice_path(@order)
    assert_includes response.body, @order.invoice_number

    mark_paid(@order)
    get order_invoice_path(@order)
    assert_includes response.body, @order.invoice_number
  end

  test "invoice is shown for shipped and completed orders" do
    mark_paid(@order)
    @order.update!(status: :shipped, courier: "JNE", tracking_number: "JNE123")
    get order_invoice_path(@order)
    assert_response :success

    @order.update!(status: :completed, completed_at: Time.current)
    get order_invoice_path(@order)
    assert_response :success
    assert_includes response.body, "Lunas"
  end

  test "invoice of an order canceled before payment is labeled Dibatalkan" do
    @order.cancel

    get order_invoice_path(@order)

    assert_response :success
    assert_includes response.body, "Dibatalkan"
    assert_not_includes response.body, "Belum dibayar"
    assert_not_includes response.body, "Lunas"
  end

  test "invoice of an order canceled after payment is labeled Dibatalkan" do
    mark_paid(@order)
    @order.cancel

    get order_invoice_path(@order)

    assert_response :success
    assert_includes response.body, "Dibatalkan"
    assert_not_includes response.body, "Lunas"
  end

  test "another user's order is not found" do
    sign_out
    sign_in_as @other_user

    get order_invoice_path(@order)

    assert_response :not_found
  end

  test "guest who is not logged in is redirected to the login page" do
    sign_out

    get order_invoice_path(@order)

    assert_redirected_to new_session_path
  end

  test "order page shows the invoice link even when unpaid" do
    get order_path(@order)

    assert_select "a[href=?]", order_invoice_path(@order), text: /invoice/i
    assert_includes response.body, @order.invoice_number
  end

  test "paid order page still shows the invoice link" do
    mark_paid(@order)

    get order_path(@order)

    assert_select "a[href=?]", order_invoice_path(@order), text: /invoice/i
  end
end
