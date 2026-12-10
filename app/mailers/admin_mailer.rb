# Emails for the shop staff (users with role admin). Customer emails live in OrderMailer.
class AdminMailer < ApplicationMailer
  # A customer uploaded a transfer proof: an admin has to check it and confirm or reject the payment.
  # One email addressed to every admin, so whoever is free can handle it.
  def payment_submitted(payment)
    @payment = payment
    @order   = payment.order
    admins   = User.admin.pluck(:email_address)
    # No admin account yet: return without calling mail, so nothing is sent
    # (sending with an empty "to" would fail at the SMTP server).
    return if admins.empty?

    mail subject: "Pembayaran baru menunggu verifikasi: #{@order.invoice_number}", to: admins
  end
end
