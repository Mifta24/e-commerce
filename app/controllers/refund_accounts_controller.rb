# The customer tells the store where a manual refund goes. Only for refunds of the customer's own orders.
class RefundAccountsController < ApplicationController
  def update
    order  = current_user.orders.find(params[:order_id])
    refund = order.refunds.find(params[:refund_id])

    if refund.submit_account(bank: params[:account_bank], number: params[:account_number], holder: params[:account_holder])
      redirect_to order_path(order), notice: "Rekening tujuan refund tersimpan. Admin akan mentransfer dana ke rekening ini."
    else
      redirect_to order_path(order), alert: refund.errors.full_messages.to_sentence
    end
  end
end
