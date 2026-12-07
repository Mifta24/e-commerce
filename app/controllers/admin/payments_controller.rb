class Admin::PaymentsController < Admin::BaseController
  before_action :set_payment

  def confirm
    # only proofs awaiting verification, and only while the order is still pending
    if @payment.submitted? && @payment.order.pending?
      @payment.confirm!
      redirect_to admin_order_path(@payment.order), notice: "Pembayaran dikonfirmasi. Pesanan sekarang berstatus paid."
    else
      redirect_to admin_order_path(@payment.order), alert: "Pembayaran ini tidak bisa dikonfirmasi."
    end
  end

  def reject
    reason = params[:note].to_s.strip

    if reason.blank?
      redirect_to admin_order_path(@payment.order), alert: "Alasan penolakan wajib diisi."
    elsif @payment.submitted?
      @payment.reject!(reason)
      redirect_to admin_order_path(@payment.order), notice: "Pembayaran ditolak. Pelanggan bisa mengunggah bukti baru."
    else
      redirect_to admin_order_path(@payment.order), alert: "Pembayaran ini sudah diproses."
    end
  end

  private

  def set_payment
    @payment = Payment.find(params[:id])
  end
end
