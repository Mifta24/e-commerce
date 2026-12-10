require "test_helper"

# AdminMailer.payment_submitted: a customer uploaded a transfer proof, the admins must verify it.
class AdminMailerTest < ActionMailer::TestCase
  setup do
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @admin2   = User.create!(name: "Admin 2", email_address: "admin2@example.com", password: "password", role: :admin)
    @product  = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order    = create_order(user: @customer, product: @product, status: :pending)
    @payment  = @order.payments.create!(channel: :gateway, status: :submitted, amount: @order.total,
                                        sender_name: "Budi Santoso", sender_bank: "BCA")
  end

  # Every admin gets it, and the customer does NOT (it is staff information).
  test "goes to every admin and never to the customer" do
    email = AdminMailer.payment_submitted(@payment)

    assert_equal %w[admin@example.com admin2@example.com].sort, email.to.sort
    assert_not_includes email.to, "budi@example.com"
    assert_includes email.subject, @order.invoice_number
  end

  # What the admin needs to verify the transfer, in both versions.
  test "shows the payment details and links to the admin order page" do
    email = AdminMailer.payment_submitted(@payment)
    admin_url = "http://example.com/admin/orders/#{@order.id}"

    [ email.html_part.body.to_s, email.text_part.body.to_s ].each do |body|
      assert_includes body, "Budi Santoso"
      assert_includes body, "BCA"
      assert_match(/10\.000/, body)
      assert_includes body, admin_url
    end
  end

  # No admin account yet: nothing is sent (an email with no recipient would fail at the SMTP server).
  test "sends nothing when there is no admin" do
    User.admin.delete_all

    assert_emails 0 do
      AdminMailer.payment_submitted(@payment).deliver_now
    end
  end
end
