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

  test "filling in the account for the first time is audited, without the account itself" do
    assert_difference -> { AuditLog.where(action: "refund.account_submitted").count }, 1 do
      submit
    end

    log = AuditLog.where(action: "refund.account_submitted").sole
    assert_equal @refund, log.auditable
    assert_equal @user, log.actor
    assert_equal @order.id, log.details["order_id"]
    # a log must never leak the account
    %w[0123456789 BCA Santoso].each { |secret| assert_not_includes log.details.to_s, secret }
  end

  test "changing an account that was already filled in is audited as a change" do
    submit
    assert_difference -> { AuditLog.where(action: "refund.account_changed").count }, 1 do
      submit(account_number: "9876543210")
    end

    log = AuditLog.where(action: "refund.account_changed").sole
    assert_equal @refund, log.auditable
    assert_equal @user, log.actor
    %w[0123456789 9876543210].each { |secret| assert_not_includes log.details.to_s, secret }
    assert_equal 1, AuditLog.where(action: "refund.account_submitted").count
  end

  test "a refused account leaves no audit entry" do
    assert_no_difference -> { AuditLog.where("action LIKE 'refund.account_%'").count } do
      submit(account_number: "12")                       # invalid
      @refund.update!(status: :succeeded)
      submit(account_number: "9876543210")               # already paid out
    end
  end

  test "the account is not saved when its audit entry cannot be written" do
    original = AuditLog.method(:record!)
    AuditLog.define_singleton_method(:record!) { |*, **| raise ActiveRecord::RecordInvalid }

    submit

    # Rails turns RecordInvalid into a 422 response; the point is that nothing was saved
    assert_response :unprocessable_content
    assert_nil @refund.reload.account_number
  ensure
    AuditLog.define_singleton_method(:record!, original)
  end

  test "too many account submissions are redirected back to the order with a warning" do
    # the test cache stores nothing; simulate a count that is already over the limit
    RefundAccountsController.cache_store.define_singleton_method(:increment) { |*, **| 99 }

    submit

    assert_redirected_to order_path(@order)
    assert_match(/terlalu sering/, flash[:alert])
    assert_nil @refund.reload.account_number
  ensure
    RefundAccountsController.cache_store.singleton_class.remove_method(:increment)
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
