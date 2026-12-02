class InvoicesController < ApplicationController
  layout "invoice"

  # Hanya pemilik pesanan; pesanan yang belum pernah dibayar belum punya invoice.
  def show
    @order = current_user.orders.find(params[:order_id])

    @items = @order.order_items.order(:id)
    @payment = @order.payments.confirmed.order(:id).first
  end
end
