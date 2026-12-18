class PaymentsController < ApplicationController
  rate_limit to: 5, within: 10.minutes, only: :create, by: -> { current_user.id },
  with: -> { redirect_to order_path(params[:order_id]), alert: "Anda terlalu sering membuat pembayaran." }
  def create
    order = current_user.orders.find(params[:order_id])

    unless order.awaiting_payment? && order.payment_deadline.future?
      return redirect_to order_path(order),
                        alert: "Pesanan ini tidak sedang menunggu pembayaran."
    end

    payment = order.payments.new(amount: order.total)

    unless assign_image_attributes(payment, payment_params, :proof)
      return redirect_to order_path(order),
                        alert: payment.errors.full_messages.to_sentence
    end

    saved = order.with_lock do
      unless order.awaiting_payment? && order.payment_deadline.future?
        payment.errors.add(:base, "Pesanan ini tidak sedang menunggu pembayaran.")
        next false
      end

      payment.save
    end
    if saved
      Notifier.call(:payment_submitted, payment)
      redirect_to order_path(order),
                  notice: "Bukti pembayaran terkirim. Mohon tunggu verifikasi admin."
    else
      redirect_to order_path(order), alert: payment.errors.full_messages.to_sentence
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
