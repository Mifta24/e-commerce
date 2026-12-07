class InvoicesController < ApplicationController
  layout "invoice"

  # Only the order owner; an order that has never been paid has no invoice yet.
  def show
    @order = current_user.orders.find(params[:order_id])

    @items = @order.order_items.order(:id)
    @payment = @order.payments.confirmed.order(:id).first
  end
end
