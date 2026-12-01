  class Admin::RefundsController < Admin::BaseController
  before_action :set_refund

  # Refund transfer manual: admin sudah mentransfer balik di luar aplikasi, lalu mencatatnya di sini.
  def complete
    note = params[:note].to_s.strip

    if note.blank?
      redirect_to admin_order_path(@refund.order), alert: "Catatan wajib diisi."
    elsif @refund.requested?
      @refund.update!(status: :succeeded, note: note, processed_at: Time.current)
      redirect_to admin_order_path(@refund.order), notice: "Refund ditandai selesai."
    else
      redirect_to admin_order_path(@refund.order), alert: "Refund ini sudah diproses."
    end
  end

  # Mengulang refund yang gagal: baris baru, supaya riwayat kegagalan tetap tersimpan.
  def retry
    if @refund.failed?
      baru = Refund.request!(payment: @refund.payment, reason: "Ulangi: #{@refund.reason}")
      SubmitRefundJob.perform_later(baru.id) if baru.payment.gateway?
      redirect_to admin_order_path(@refund.order), notice: "Refund diulang."
    else
      redirect_to admin_order_path(@refund.order), alert: "Hanya refund yang gagal yang bisa diulang."
    end
  end

  private

  # Gunakan before_action untuk memuat refund berdasarkan ID dari parameter. Ini memastikan bahwa setiap tindakan dalam controller ini memiliki akses ke objek refund yang relevan.
  def set_refund
    @refund = Refund.find(params[:id])
  end
end