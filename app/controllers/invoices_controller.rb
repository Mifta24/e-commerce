class InvoicesController < ApplicationController
  layout "invoice"

  # Hanya pemilik pesanan; pesanan yang belum pernah dibayar belum punya invoice.
  def show
    @order = current_user.orders.find(params[:order_id])
    return redirect_to order_path(@order), alert: "Invoice terbit setelah pesanan dibayar." unless @order.invoiced?

    @items = @order.order_items.order(:id)
    @payment = @order.payments.confirmed.order(:id).first
  end
end
