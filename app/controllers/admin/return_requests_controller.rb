class Admin::ReturnRequestsController < Admin::BaseController
  before_action :set_return_request

  def approve
    if @return_request.approve(admin_note: params[:admin_note], internal_note: params[:internal_note])
      redirect_to admin_order_path(@return_request.order),
                  notice: "Permintaan pengembalian disetujui. Pelanggan diminta mengirim barang kembali."
    else
      redirect_to admin_order_path(@return_request.order), alert: @return_request.errors.full_messages.to_sentence
    end
  end

  def reject
    if @return_request.reject(admin_note: params[:admin_note], internal_note: params[:internal_note])
      redirect_to admin_order_path(@return_request.order), notice: "Permintaan pengembalian ditolak."
    else
      redirect_to admin_order_path(@return_request.order), alert: @return_request.errors.full_messages.to_sentence
    end
  end

  private

  def set_return_request
    @return_request = ReturnRequest.find(params[:id])
  end
end