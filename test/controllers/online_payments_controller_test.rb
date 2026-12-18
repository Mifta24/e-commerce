require "test_helper"

class OnlinePaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user       = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other_user = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @product    = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order      = create_order(user: @user, product: @product, status: :pending)
    sign_in_as @user
  end

  test "starting an online payment creates a waiting Payment and redirects to the gateway page" do
    assert_difference -> { Payment.count }, 1 do
      post order_online_payment_path(@order)
    end

    payment = @order.payments.last
    assert payment.gateway?
    assert payment.waiting?
    assert_match(/\Ach_/, payment.external_id)
    assert_redirected_to "/fake_gateway/charges/#{payment.external_id}"
    assert_equal order_url(@order), FakeGateway::Charge.find_by!(external_id: payment.external_id).return_url
  end

  test "pressing pay online twice creates only one payment" do
    post order_online_payment_path(@order)

    assert_no_difference -> { Payment.count } do
      post order_online_payment_path(@order)
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak sedang menunggu pembayaran.", flash[:alert]
  end

  test "another user's order is not found" do
    sign_out
    sign_in_as @other_user

    assert_no_difference -> { Payment.count } do
      post order_online_payment_path(@order)
    end
    assert_response :not_found
  end

  test "an already paid order cannot be paid again" do
    @order.update!(status: :paid)

    assert_no_difference -> { Payment.count } do
      post order_online_payment_path(@order)
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak sedang menunggu pembayaran.", flash[:alert]
  end

  test "without login, redirects to the login page" do
    sign_out

    post order_online_payment_path(@order)

    assert_redirected_to new_session_path
  end

  test "order page offers online payment alongside manual transfer" do
    get order_path(@order)

    assert_select "button, input[type=submit]", text: /Bayar online/
    assert_select "form[action=?]", order_payments_path(@order) # the manual proof upload form is still present
  end

  test "after the online payment is created, the order page shows waiting and a continue link" do
    post order_online_payment_path(@order)
    payment = @order.payments.last

    get order_path(@order)

    assert_select "body", text: /Menunggu pembayaran online/
    assert_select "a[href=?]", payment.pay_url, text: /Lanjutkan pembayaran/
    assert_select "form[action=?]", order_payments_path(@order), count: 0
  end

  test "a failed online payment shows the reason and can be retried" do
    @order.payments.create!(channel: :gateway, status: :failed, amount: 10_000, failure_reason: "Gateway sedang gangguan")

    get order_path(@order)

    assert_select "body", text: /Gateway sedang gangguan/
    assert_select "button, input[type=submit]", text: /Bayar online/
  end

  test "waiting payment without a pay_url does not show an empty link" do
    @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000)

    get order_path(@order)

    assert_select "body", text: /Menunggu pembayaran online/
    assert_select "a", text: /Lanjutkan pembayaran/, count: 0
  end

  test "too many online payment attempts are redirected back to the order with a warning" do
    # the test cache stores nothing; simulate a count that is already over the limit
    OnlinePaymentsController.cache_store.define_singleton_method(:increment) { |*, **| 99 }

    assert_no_difference -> { Payment.count } do
      post order_online_payment_path(@order)
    end

    assert_redirected_to order_path(@order)
    assert_match(/terlalu sering/, flash[:alert])
  ensure
    OnlinePaymentsController.cache_store.singleton_class.remove_method(:increment)
  end
end
