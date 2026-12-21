class Admin::RefundsController < Admin::BaseController
  before_action :set_refund

  # Manual transfer refund: the admin has already transferred the money back outside the app, then records it here.
  # Locked together with Refund#submit_account, so the account cannot change between the check and the update.
  def complete
    note = params[:note].to_s.strip
    alert = nil

    @refund.with_lock do
      alert = complete_blocker(note)
      unless alert
        @refund.update!(status: :succeeded, note: note, processed_at: Time.current)
        @refund.audit!("refund.completed", "note" => note)
      end
    end

    if alert
      redirect_to admin_order_path(@refund.order), alert: alert
    else
      Notifier.call(:refund_succeeded, @refund)
      redirect_to admin_order_path(@refund.order), notice: "Refund ditandai selesai."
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

  # nil when the refund may be marked as paid out; otherwise the reason. Runs on the locked row.
  def complete_blocker(note)
    return "Catatan wajib diisi." if note.blank?
    return "Refund ini sudah diproses." unless @refund.requested?
    return "Pelanggan belum mengisi rekening tujuan refund." if @refund.awaiting_account?

    # The form carries the account the admin saw. If the customer changed it meanwhile, the admin must look again.
    if @refund.payment.manual? && params[:account_number].to_s != @refund.account_number
      "Rekening tujuan baru saja diubah pelanggan. Periksa lagi sebelum menandai selesai."
    end
  end

  # Loaded by a before_action from the ID param, so every action in this controller has access to the relevant refund.
  def set_refund
    @refund = Refund.find(params[:id])
  end
end
