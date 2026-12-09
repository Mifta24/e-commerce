require "test_helper"

class RefundTest < ActiveSupport::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :paid)
    @payment = @order.payments.create!(channel: :gateway, status: :confirmed, amount: 10_000,
                                       external_id: "ch_abc", paid_at: Time.current)
  end

  test "request! creates a requested refund for the payment amount" do
    refund = Refund.request!(payment: @payment, reason: "Pesanan dibatalkan")

    assert refund.persisted?
    assert refund.requested?
    assert_equal 10_000, refund.amount
    assert_equal @order, refund.order
    assert_equal @payment, refund.payment
    assert_equal "Pesanan dibatalkan", refund.reason
  end

  test "request! twice for the same payment returns the same refund" do
    first = Refund.request!(payment: @payment, reason: "a")

    assert_no_difference -> { Refund.count } do
      assert_equal first, Refund.request!(payment: @payment, reason: "b")
    end
  end

  test "request! after a previous failed refund creates a new refund" do
    first = Refund.request!(payment: @payment, reason: "a")
    first.update!(status: :failed)

    second = Refund.request!(payment: @payment, reason: "again")

    assert_not_equal first, second
    assert second.requested?
    assert_equal 2, @payment.refunds.count
  end

  test "request! rejects a payment that is not yet confirmed" do
    other_order = create_order(user: @user, product: @product, status: :pending)
    unconfirmed = other_order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_other")

    assert_raises(ArgumentError) { Refund.request!(payment: unconfirmed, reason: "x") }
  end

  test "the database rejects two active refunds for one payment" do
    Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :requested, reason: "a")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :succeeded, reason: "b")
    end
  end

  test "the database allows many failed refunds for one payment" do
    assert_nothing_raised do
      2.times { Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :failed, reason: "x") }
    end
  end

  test "refund external_id is unique when present" do
    Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :failed, reason: "a", external_id: "rf_1")

    assert_raises(ActiveRecord::RecordNotUnique) do
      Refund.create!(order: @order, payment: @payment, amount: 10_000, status: :failed, reason: "b", external_id: "rf_1")
    end
  end

  # ---- destination account for manual refunds ----

  # a confirmed manual transfer, with the sender details from the transfer proof
  def manual_refund
    @payment.update_columns(channel: Payment.channels[:manual], sender_name: "Budi Santoso", sender_bank: "BCA")
    Refund.request!(payment: @payment.reload, reason: "Pesanan dibatalkan")
  end

  test "a manual refund awaits the customer's account" do
    refund = manual_refund

    assert refund.awaiting_account?
    assert refund.account_editable?
  end

  test "a gateway refund never asks for an account" do
    refund = Refund.request!(payment: @payment, reason: "Pesanan dibatalkan")

    assert_not refund.awaiting_account?
    assert_not refund.account_editable?
  end

  test "submit_account stores the account, without spaces or dashes in the number" do
    refund = manual_refund

    assert refund.submit_account(bank: "BNI", number: " 0123-4567 89 ", holder: "  Budi   Santoso "),
           refund.errors.full_messages.to_sentence

    refund.reload
    assert_equal "BNI", refund.account_bank
    assert_equal "0123456789", refund.account_number
    assert_equal "Budi Santoso", refund.account_holder
    assert_not refund.awaiting_account?
  end

  test "submit_account can change the account while the refund is still waiting" do
    refund = manual_refund
    refund.submit_account(bank: "BNI", number: "0123456789", holder: "Budi")

    assert refund.submit_account(bank: "BRI", number: "9876543210", holder: "Budi")
    assert_equal "9876543210", refund.reload.account_number
  end

  test "submit_account rejects an unknown bank, a bad number, and a blank holder" do
    refund = manual_refund
    [
      { bank: "Bank Antah", number: "0123456789", holder: "Budi" },
      { bank: "BCA", number: "12345", holder: "Budi" },           # too short
      { bank: "BCA", number: "1" * 21, holder: "Budi" },          # too long
      { bank: "BCA", number: "0123abc789", holder: "Budi" },      # not only digits
      { bank: "BCA", number: "0123456789", holder: " " }
    ].each do |account|
      assert_not refund.submit_account(**account), "#{account} must be rejected"
      assert refund.errors.any?
      assert_nil refund.reload.account_number
    end
  end

  test "submit_account is refused for a gateway refund" do
    refund = Refund.request!(payment: @payment, reason: "Pesanan dibatalkan")

    assert_not refund.submit_account(bank: "BCA", number: "0123456789", holder: "Budi")
    assert_includes refund.errors[:base], "Rekening tujuan refund ini tidak bisa diubah lagi."
    assert_nil refund.reload.account_number
  end

  test "submit_account is refused once the refund is paid out" do
    refund = manual_refund
    refund.submit_account(bank: "BCA", number: "0123456789", holder: "Budi")
    refund.update!(status: :succeeded)

    assert_not refund.submit_account(bank: "BRI", number: "9876543210", holder: "Orang Lain")
    assert_equal "0123456789", refund.reload.account_number
  end
end
