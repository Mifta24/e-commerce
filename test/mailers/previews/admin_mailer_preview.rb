# See the admin emails in the browser: http://localhost:3000/rails/mailers/admin_mailer
class AdminMailerPreview < ActionMailer::Preview
  def payment_submitted
    order = Order.order(:id).last or raise "Belum ada pesanan di database development. Checkout sekali dulu."
    # Unsaved, so previewing never touches real payments.
    payment = Payment.new(order: order, amount: order.total, sender_name: "Budi Santoso",
                          sender_bank: "BCA", created_at: Time.current)
    AdminMailer.payment_submitted(payment)
  end
end
