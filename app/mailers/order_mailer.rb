class OrderMailer < ApplicationMailer
  def order_created(order)
    @order = order
    mail subject: "Pesanan #{order.invoice_number} berhasil dibuat", to: order.user.email_address
  end

  # The payment emails also set @order, so their views can reuse the same partials (items, button).
  def payment_confirmed(payment)
    @payment = payment
    @order   = payment.order
    mail subject: "Pembayaran #{@order.invoice_number} sudah dikonfirmasi", to: @order.user.email_address
  end

  def payment_rejected(payment)
    @payment = payment
    @order   = payment.order
    mail subject: "Pembayaran #{@order.invoice_number} ditolak", to: @order.user.email_address
  end

  def order_shipped(order)
    @order = order
    mail subject: "Pesanan #{order.invoice_number} sedang dikirim", to: order.user.email_address
  end

  def unpaid_reminder(order)
    @order = order
    mail subject: "Segera bayar pesanan #{order.invoice_number}", to: order.user.email_address
  end

  def order_auto_canceled(order)
    @order = order
    mail subject: "Pesanan #{order.invoice_number} dibatalkan otomatis", to: order.user.email_address
  end
end
