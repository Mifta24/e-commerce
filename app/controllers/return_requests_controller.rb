class ReturnRequestsController < ApplicationController
  before_action :set_order
  before_action :require_returnable, only: %i[new create]

  def new
    @return_request = @order.return_requests.new
  end

  def create
    @return_request = @order.return_requests.new(return_request_params.merge(user: current_user))

    if @return_request.save
      redirect_to order_path(@order), notice: "Permintaan pengembalian terkirim. Mohon tunggu persetujuan admin."
    else
      render :new, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_to order_path(@order), alert: "Pesanan ini sudah punya permintaan pengembalian."
  end

  def cancel
  retur = @order.active_return_request

    if retur&.cancel
      redirect_to order_path(@order), notice: "Permintaan pengembalian dibatalkan."
    else
      redirect_to order_path(@order), alert: "Permintaan ini tidak bisa dibatalkan."
    end
  end

  private

  def set_order
    @order = current_user.orders.find(params[:order_id])
  end

  # untuk memasatikan alasan pengembalian
  def require_returnable
    alasan = @order.return_blocker
    redirect_to order_path(@order), alert: alasan if alasan
  end

  def return_request_params
    params.expect(return_request: [ :reason, :description, photos: [] ])
  end
end