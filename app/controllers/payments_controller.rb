class PaymentsController < ApplicationController
  def create
    order = current_user.orders.find(params[:order_id])

    if !order.awaiting_payment?
      redirect_to order_path(order), alert: "Pesanan ini tidak sedang menunggu pembayaran."
    else
      payment = order.payments.new(amount: order.total)

      if assign_image_attributes(payment, payment_params, :proof) && payment.save
        Notifier.call(:payment_submitted, payment)
        redirect_to order_path(order), notice: "Bukti pembayaran terkirim. Mohon tunggu verifikasi admin."
      else
        redirect_to order_path(order), alert: payment.errors.full_messages.to_sentence
      end
    end
  rescue ActiveRecord::RecordNotUnique
    # the submit button was pressed twice, or two tabs at once
    redirect_to order_path(order), alert: "Bukti pembayaran sudah dikirim."
  end

  private

  def payment_params
    require_file_uploads(params.expect(payment: [ :sender_name, :sender_bank, :proof ]), :proof)
  end
end
