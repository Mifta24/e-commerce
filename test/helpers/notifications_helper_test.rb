require "test_helper"

# NotificationsHelper turns a stored notification (kind + record) into:
#   notification_text(notification)        -> the sentence shown in the list, in Indonesian
#   notification_target_path(notification) -> where clicking it goes
#
# The text is built at DISPLAY time, not stored in the table. So if we improve a sentence later,
# old notifications show the new sentence too, and the table stays small.
class NotificationsHelperTest < ActionView::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 5)
    @order   = create_completed_order(user: @user, product: @product)
    # order_delivered is only ever sent for an order that has been marked delivered, so its sentence needs delivered_at
    @order.update_columns(delivered_at: 3.days.ago)
    @payment = @order.payments.confirmed.sole
    @return_request = create_return_request(@order)
    @refund  = create_refund(@order)
  end

  # Which record each kind is about (the same pairs as the design table).
  def record_for(kind)
    case kind
    when "order_created", "order_shipped", "order_delivered", "unpaid_reminder", "order_auto_canceled" then @order
    when "payment_submitted", "payment_confirmed", "payment_rejected" then @payment
    when "refund_succeeded", "refund_account_needed", "refund_account_submitted" then @refund
    else @return_request
    end
  end

  def build(kind, user: @user)
    Notification.new(user: user, kind: kind, notifiable: record_for(kind))
  end

  # Every kind must have a sentence, and the sentence must say WHICH order it is about.
  test "every kind has a text that mentions the invoice number" do
    Notification::KINDS.each do |kind|
      text = notification_text(build(kind))

      assert text.present?, "no text for #{kind}"
      assert_includes text, @order.invoice_number, "the #{kind} text does not mention the invoice number"
    end
  end

  test "order_delivered text names the invoice and the deadline to finish or return" do
    @order.update_columns(delivered_at: Time.zone.local(2026, 12, 1, 10, 0, 0))

    assert_equal "Pesanan #{@order.invoice_number} sudah sampai. Selesaikan pesanan atau ajukan pengembalian sebelum 04-12-2026.",
                 notification_text(build("order_delivered"))
  end

  test "order_delivered text stays the same after the order is completed" do
    @order.update_columns(delivered_at: Time.zone.local(2026, 12, 1, 10, 0, 0))
    before = notification_text(build("order_delivered"))

    @order.update_columns(status: Order.statuses[:completed], completed_at: Time.zone.local(2026, 12, 2, 10, 0, 0))

    assert_equal before, notification_text(build("order_delivered"))
  end

  # Two kinds must not read the same, otherwise the user cannot tell them apart.
  test "every kind has a different text" do
    texts = Notification::KINDS.map { |kind| notification_text(build(kind)) }

    assert_equal texts.size, texts.uniq.size
  end

  # The text is plain text. Rails escapes it when it is put into HTML (<%= %>),
  # so it must NOT be marked html_safe (that would switch the escaping off).
  test "the text is not marked html_safe" do
    assert_not notification_text(build("order_created")).html_safe?
  end

  # --- where a click goes ------------------------------------------------------

  # Customer notifications open the customer's order page, whatever the record is
  # (the payment, return request and refund are all shown on that page).
  test "customer kinds open the customer's order page" do
    %w[order_created order_shipped order_delivered payment_confirmed payment_rejected
       return_approved return_rejected return_accepted return_item_rejected return_not_received
       refund_succeeded refund_account_needed unpaid_reminder order_auto_canceled].each do |kind|
      assert_equal order_path(@order), notification_target_path(build(kind)), "wrong target for #{kind}"
    end
  end

  # Admin notifications open the admin page of the order, where the admin can act on it.
  test "admin kinds open the admin order page" do
    %w[payment_submitted return_submitted refund_account_submitted].each do |kind|
      assert_equal admin_order_path(@order), notification_target_path(build(kind, user: @admin)), "wrong target for #{kind}"
    end
  end
end
