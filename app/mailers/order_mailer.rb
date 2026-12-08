class OrderMailer < ApplicationMailer
  def order_created(order)
    @order = order
    mail subject: "Pesanan #{order.invoice_number} berhasil dibuat", to: order.user.email_address
  end
  def payment_confirmed(payment)
    @payment = payment
    mail subject: "Pembayaran #{payment.order.invoice_number} berhasil dibuat", to: payment.order.user.email_address
  end
  def payment_rejected(payment)
    @payment = payment
    mail subject: "Pembayaran #{payment.order.invoice_number} ditolak", to: payment.order.user.email_address
  end
  def order_shipped(order)
    @order = order
    mail subject: "Pesanan #{order.invoice_number} berhasil dikirim", to: order.user.email_address
  end
end
