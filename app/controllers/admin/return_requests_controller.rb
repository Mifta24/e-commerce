class Admin::ReturnRequestsController < Admin::BaseController
  before_action :set_return_request, except: :index

  # index: lists all return requests, with an optional status filter
  def index
    # only a known status value is used; otherwise the list is not filtered
    @status = ReturnRequest.statuses.key?(params[:status].to_s) ? params[:status].to_s : nil

    @return_requests = ReturnRequest.includes(:order, :user).order(created_at: :desc, id: :desc)
    @return_requests = @return_requests.where(status: @status) if @status
    @return_requests = @return_requests.page(params[:page]).per(20)
  end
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


  # Marks the item as received and in acceptable condition, so a refund is created and stock is restored
  def accept
    if @return_request.accept(admin_note: params[:admin_note], internal_note: params[:internal_note])
      redirect_to admin_order_path(@return_request.order), notice: "Barang diterima dan layak. Refund dibuat dan stok dikembalikan."
    else
      redirect_to admin_order_path(@return_request.order), alert: @return_request.errors.full_messages.to_sentence
    end
  end

  # Marks the item as received but not acceptable, so no refund is created and stock is not restored
  def reject_item
    if @return_request.reject_item(admin_note: params[:admin_note], internal_note: params[:internal_note])
      redirect_to admin_order_path(@return_request.order), notice: "Barang diperiksa dan ditandai tidak layak."
    else
      redirect_to admin_order_path(@return_request.order), alert: @return_request.errors.full_messages.to_sentence
    end
  end

  # Marks the item as not received, so no refund is created and stock is not restored
  def not_received
    if @return_request.mark_not_received(admin_note: params[:admin_note], internal_note: params[:internal_note])
      redirect_to admin_order_path(@return_request.order), notice: "Permintaan ditutup: barang tidak sampai."
    else
      redirect_to admin_order_path(@return_request.order), alert: @return_request.errors.full_messages.to_sentence
    end
  end
  

  private
  # Sets @return_request for use in all actions of this controller
  def set_return_request
    @return_request = ReturnRequest.find(params[:id])
  end
end
