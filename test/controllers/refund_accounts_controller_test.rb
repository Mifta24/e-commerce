require "test_helper"

# The customer tells the store where a manual refund goes (bank, account number, holder).
class RefundAccountsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :canceled)
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: "ch_abc", paid_at: Time.current)
    # a manual transfer; the sender details come from the transfer proof
    @payment.update_columns(channel: Payment.channels[:manual], sender_name: "Budi Santoso", sender_bank: "BNI")
    @refund = Refund.request!(payment: @payment.reload, reason: "Pesanan dibatalkan")
    sign_in_as @user
  end

  def submit(**account)
    patch order_refund_account_path(@order, @refund),
          params: { account_bank: "BCA", account_number: "0123456789", account_holder: "Budi Santoso" }.merge(account)
  end

  test "the order page asks for the account, prefilled from the transfer proof" do
    get order_path(@order)

    assert_select "body", text: /Isi rekening tujuan/
    assert_select "form[action=?]", order_refund_account_path(@order, @refund) do
      assert_select "select[name=account_bank] option[selected]", text: "BNI"
      assert_select "input[name=account_holder][value=?]", "Budi Santoso"
      assert_select "input[name=account_number]"
    end
  end

  test "the customer saves the account" do
    submit

    assert_redirected_to order_path(@order)
    assert flash[:notice].present?
    @refund.reload
    assert_equal [ "BCA", "0123456789", "Budi Santoso" ], [ @refund.account_bank, @refund.account_number, @refund.account_holder ]
  end

  test "after saving, the page shows where the money goes and still allows a change" do
    submit

    get order_path(@order)

    assert_select ".refund-account", text: /BCA.*0123456789.*Budi Santoso/m
    assert_select "form[action=?]", order_refund_account_path(@order, @refund)
  end

  test "an invalid account is not saved and the reason is shown" do
    submit(account_number: "12")

    assert_redirected_to order_path(@order)
    assert flash[:alert].present?
    assert_nil @refund.reload.account_number
  end

  test "a paid-out refund shows the account but can no longer be changed" do
    submit
    @refund.update!(status: :succeeded)

    get order_path(@order)
    assert_select ".refund-account", text: /0123456789/
    assert_select "form[action=?]", order_refund_account_path(@order, @refund), count: 0

    submit(account_number: "9876543210")
    assert flash[:alert].present?
    assert_equal "0123456789", @refund.reload.account_number
  end

  test "a gateway refund does not ask for an account" do
    @payment.update_columns(channel: Payment.channels[:gateway])

    get order_path(@order)

    assert_select "form[action=?]", order_refund_account_path(@order, @refund), count: 0
  end

  test "another customer cannot fill in the account" do
    other = User.create!(name: "Lain", email_address: "lain@example.com", password: "password")
    sign_out
    sign_in_as other

    submit(account_number: "9999999999")

    assert_response :not_found
    assert_nil @refund.reload.account_number
  end
end
