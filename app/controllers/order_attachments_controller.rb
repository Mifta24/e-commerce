class OrderAttachmentsController < ApplicationController
  before_action :set_order

  def payment_proof
    proof = @order.payments.find(params[:payment_id]).proof
    raise ActiveRecord::RecordNotFound unless proof.attached?

    serve_attachment(proof)
  end

  def return_photo
    return_request = @order.return_requests.find(params[:return_request_id])
    serve_attachment(return_request.photos.find(params[:id]))
  end

  private

  def set_order
    orders = admin? ? Order.all : current_user.orders
    @order = orders.find(params[:order_id])
  end

  def serve_attachment(attachment)
    blob = attachment.blob
    no_store
    send_data blob.download, type: blob.content_type_for_serving,
              disposition: blob.forced_disposition_for_serving || "inline", filename: blob.filename.to_s
  end
end
