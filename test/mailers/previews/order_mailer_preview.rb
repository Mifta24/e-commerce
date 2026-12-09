# See every order email in the browser: http://localhost:3000/rails/mailers/order_mailer
#
# Previews only render the email; nothing is sent and nothing is saved. They use the newest
# order in your development database, so check out at least once before opening them.
class OrderMailerPreview < ActionMailer::Preview
  def order_created
    OrderMailer.order_created(order)
  end

  def payment_confirmed
    OrderMailer.payment_confirmed(payment)
  end

  def payment_rejected
    OrderMailer.payment_rejected(payment(note: "Nominal transfer tidak sesuai dengan total pesanan."))
  end

  def order_shipped
    # Filled in memory only (not saved) so the preview works even for an order that was never shipped.
    shipped = order
    shipped.courier ||= "JNE"
    shipped.tracking_number ||= "JNE1234567890"
    OrderMailer.order_shipped(shipped)
  end

  def unpaid_reminder
    OrderMailer.unpaid_reminder(order)
  end

  def order_auto_canceled
    OrderMailer.order_auto_canceled(order)
  end

  private

  def order
    Order.order(:id).last or raise "Belum ada pesanan di database development. Checkout sekali dulu."
  end

  # An unsaved payment, so previewing never touches real payment records.
  def payment(note: nil)
    Payment.new(order: order, amount: order.total, note: note)
  end
end
