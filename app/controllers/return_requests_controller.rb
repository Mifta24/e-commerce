class ReturnRequestsController < ApplicationController
  rate_limit to: 5, within: 10.minutes, only: :create, by: -> { current_user.id },
  with: -> { redirect_to order_path(params[:order_id]), alert: "Anda terlalu sering mengajukan retur. Coba lagi nanti." }
  before_action :set_order
  before_action :require_returnable, only: %i[new create]

  def new
    @return_request = @order.return_requests.new
  end

  def create
    @return_request = @order.return_requests.new(user: current_user)

    if assign_image_attributes(@return_request, return_request_params, :photos, max_files: 3) && @return_request.save
      Notifier.call(:return_submitted, @return_request)
      redirect_to order_path(@order), notice: "Permintaan pengembalian terkirim. Mohon tunggu persetujuan admin."
    else
      render :new, status: :unprocessable_entity
    end
  rescue ActiveRecord::RecordNotUnique
    redirect_to order_path(@order), alert: "Pesanan ini sudah punya permintaan pengembalian."
  end

  def cancel
    return_request = @order.active_return_request

    if return_request&.cancel
      redirect_to order_path(@order), notice: "Permintaan pengembalian dibatalkan."
    else
      redirect_to order_path(@order), alert: "Permintaan ini tidak bisa dibatalkan."
    end
  end

  # moves the return request to shipped_back, storing the courier and tracking number for the shipment back to the store
  def ship_back
  return_request = @order.active_return_request

  if return_request.nil?
    redirect_to order_path(@order), alert: "Permintaan ini tidak bisa diproses."
  elsif return_request.ship_back(courier: params[:return_courier], tracking_number: params[:return_tracking_number])
    redirect_to order_path(@order), notice: "Nomor resi tersimpan. Menunggu toko memeriksa barang."
  else
    redirect_to order_path(@order), alert: return_request.errors.full_messages.to_sentence
  end
end

  private

  def set_order
    @order = current_user.orders.find(params[:order_id])
  end

  # makes sure the order can be returned; otherwise shows the reason it cannot
  def require_returnable
    blocker = @order.return_blocker
    redirect_to order_path(@order), alert: blocker if blocker
  end

  def return_request_params
    require_file_uploads(params.expect(return_request: [ :reason, :description, photos: [] ]), :photos)
  end
end
