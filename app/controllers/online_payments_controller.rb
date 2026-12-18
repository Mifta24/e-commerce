class OnlinePaymentsController < ApplicationController
  rate_limit to: 5, within: 10.minutes, only: :create, by: -> { current_user.id },
  with: -> { redirect_to order_path(params[:order_id]), alert: "Anda terlalu sering membuat pembayaran online." }
  def create
    order = current_user.orders.find(params[:order_id])

    # unless runs the code when a condition is false (or nil), the opposite of if.
    # Here, if the Gateway is unavailable or the order is not awaiting payment, the user is
    # redirected back to the order detail page with a warning message.
    unless Gateway.available? && order.awaiting_payment? && order.payment_deadline.future?
      return redirect_to order_path(order), alert: "Pesanan ini tidak sedang menunggu pembayaran."
    end

    # create a new payment at the gateway, then redirect to the pay url
    payment = Payment.start_gateway_payment!(order: order, return_url: order_url(order))
    redirect_to payment.pay_url, allow_other_host: true, status: :see_other

    # catches errors raised in the method body; if one occurs, the matching rescue clause runs.
  rescue ActiveRecord::RecordNotUnique
    redirect_to order_path(order), alert: "Pembayaran online sudah dibuat."

  rescue Gateway::Error
    redirect_to order_path(order), alert: "Gagal membuat pembayaran : #{$!.message}"
  end
end
