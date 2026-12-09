require "test_helper"

# ActionMailer::TestCase builds the email object and lets us inspect it
# (recipient, subject, body) without sending anything.
class OrderMailerTest < ActionMailer::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)
  end

  # A gateway payment needs no uploaded proof, so it is the easiest valid payment to build in a test.
  def create_payment(status:, **attrs)
    @order.payments.create!(channel: :gateway, status: status, amount: @order.total, **attrs)
  end

  test "order_created goes to the customer and mentions the invoice and the total" do
    email = OrderMailer.order_created(@order)

    assert_equal [ "budi@example.com" ], email.to
    assert_includes email.subject, @order.invoice_number
    assert_match(/10[.,]?000/, email.text_part.body.to_s) # tolerant of "10.000" or "10000"
  end

  test "payment_confirmed goes to the order owner" do
    payment = create_payment(status: :confirmed, paid_at: Time.current)

    email = OrderMailer.payment_confirmed(payment)

    assert_equal [ "budi@example.com" ], email.to
    assert_includes email.subject, @order.invoice_number
  end

  # The customer needs to know WHY, so they can upload a correct proof next time.
  test "payment_rejected includes the rejection reason" do
    payment = create_payment(status: :rejected, note: "Nominal tidak sesuai")

    email = OrderMailer.payment_rejected(payment)

    assert_equal [ "budi@example.com" ], email.to
    assert_includes email.text_part.body.to_s, "Nominal tidak sesuai"
  end

  test "order_shipped includes the courier and tracking number" do
    @order.update!(status: :shipped, courier: "JNE", tracking_number: "JNE123", shipped_at: Time.current)

    email = OrderMailer.order_shipped(@order)

    assert_equal [ "budi@example.com" ], email.to
    assert_includes email.text_part.body.to_s, "JNE"
    assert_includes email.text_part.body.to_s, "JNE123"
  end

  # Each email has two versions (html + text), like passwords_mailer. A mail client picks one.
  # --- Task 7 ---------------------------------------------------------------------

  # The reminder must tell the customer WHICH order, HOW MUCH, and that time is running out.
  test "unpaid_reminder goes to the customer with the invoice and the total" do
    email = OrderMailer.unpaid_reminder(@order)

    assert_equal [ "budi@example.com" ], email.to
    assert_includes email.subject, @order.invoice_number
    assert_match(/10[.,]?000/, email.text_part.body.to_s)
  end

  test "order_auto_canceled goes to the customer with the invoice" do
    @order.update_columns(status: Order.statuses[:canceled])

    email = OrderMailer.order_auto_canceled(@order)

    assert_equal [ "budi@example.com" ], email.to
    assert_includes email.subject, @order.invoice_number
    assert_includes email.text_part.body.to_s, @order.invoice_number
  end

  test "every email has both an html and a text version" do
    %i[order_created unpaid_reminder order_auto_canceled].each do |kind|
      email = OrderMailer.public_send(kind, @order)

      assert email.html_part.present?, "#{kind}: missing .html.erb view"
      assert email.text_part.present?, "#{kind}: missing .text.erb view"
    end
  end

  # Anti-goal "XSS": the recipient name is typed by the customer. In the html version
  # it must be escaped, otherwise a name like <script> would become real markup in the email.
  test "html version escapes user-supplied text" do
    @order.update!(recipient_name: "<script>alert(1)</script>")

    html = OrderMailer.order_created(@order).html_part.body.to_s

    assert_not_includes html, "<script>alert(1)</script>"
    assert_includes html, "&lt;script&gt;"
  end
end
