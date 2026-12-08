  class Admin::RefundsController < Admin::BaseController
  before_action :set_refund

  # Manual transfer refund: the admin has already transferred the money back outside the app, then records it here.
  def complete
    note = params[:note].to_s.strip

    if note.blank?
      redirect_to admin_order_path(@refund.order), alert: "Catatan wajib diisi."
    elsif @refund.requested?
      @refund.update!(status: :succeeded, note: note, processed_at: Time.current)
      Notifier.call(:refund_succeeded, @refund)
      redirect_to admin_order_path(@refund.order), notice: "Refund ditandai selesai."
    else
      redirect_to admin_order_path(@refund.order), alert: "Refund ini sudah diproses."
    end
  end

  # Retries a failed refund by creating a new row, so the failure history is preserved.
  def retry
    if @refund.failed?
      new_refund = Refund.request!(payment: @refund.payment, reason: "Ulangi: #{@refund.reason}")
      SubmitRefundJob.perform_later(new_refund.id) if new_refund.payment.gateway?
      redirect_to admin_order_path(@refund.order), notice: "Refund diulang."
    else
      redirect_to admin_order_path(@refund.order), alert: "Hanya refund yang gagal yang bisa diulang."
    end
  end

  private

  # Loaded by a before_action from the ID param, so every action in this controller has access to the relevant refund.
  def set_refund
    @refund = Refund.find(params[:id])
  end
end