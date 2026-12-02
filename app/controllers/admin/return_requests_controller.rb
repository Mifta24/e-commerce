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



  # Action untuk menandai barang diterima dan layak, sehingga refund dibuat dan stok dikembalikan
  def accept
    if @return_request.accept(admin_note: params[:admin_note], internal_note: params[:internal_note])
      redirect_to admin_order_path(@return_request.order), notice: "Barang diterima dan layak. Refund dibuat dan stok dikembalikan."
    else
      redirect_to admin_order_path(@return_request.order), alert: @return_request.errors.full_messages.to_sentence
    end
  end

  # Action untuk menandai barang diterima tapi tidak layak, sehingga refund tidak dibuat dan stok tidak dikembalikan
  def reject_item
    if @return_request.reject_item(admin_note: params[:admin_note], internal_note: params[:internal_note])
      redirect_to admin_order_path(@return_request.order), notice: "Barang diperiksa dan ditandai tidak layak."
    else
      redirect_to admin_order_path(@return_request.order), alert: @return_request.errors.full_messages.to_sentence
    end
  end

  # Action untuk menandai barang tidak diterima, sehingga refund tidak dibuat dan stok tidak dikembalikan
  def not_received
    if @return_request.mark_not_received(admin_note: params[:admin_note], internal_note: params[:internal_note])
      redirect_to admin_order_path(@return_request.order), notice: "Permintaan ditutup: barang tidak sampai."
    else
      redirect_to admin_order_path(@return_request.order), alert: @return_request.errors.full_messages.to_sentence
    end
  end

  private
  #  set parameter @return_request untuk dipakai di semua action di controller ini
  def set_return_request
    @return_request = ReturnRequest.find(params[:id])
  end
end
