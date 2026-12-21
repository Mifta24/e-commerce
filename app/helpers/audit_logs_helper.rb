module AuditLogsHelper
  # The sentence is built when it is shown (not stored), like notification_text.
  # fetch raises KeyError for an unknown action, so a forgotten label is noticed by the test, not by an admin.
  AUDIT_ACTION_LABELS = {
    "payment.confirmed" => "Pembayaran dikonfirmasi",
    "payment.rejected"  => "Pembayaran ditolak",
    "payment.settled"   => "Pembayaran lunas (gateway)",
    "order.shipped"     => "Pesanan dikirim",
    "order.delivered"   => "Pesanan sampai",
    "order.completed"   => "Pesanan selesai",
    "order.canceled"    => "Pesanan dibatalkan",
    "refund.requested"  => "Refund diminta",
    "refund.completed"  => "Refund ditransfer admin",
    "refund.succeeded"  => "Refund berhasil (gateway)",
    "refund.failed"     => "Refund gagal (gateway)"
  }.freeze

  # The facts worth showing for an entry, as plain strings (the view escapes them).
  # Only known keys are shown, so a new key in details never appears by accident.
  AUDIT_DETAIL_LABELS = {
    "reason"          => "Alasan",
    "note"            => "Catatan",
    "courier"         => "Kurir",
    "tracking_number" => "Resi",
    "from"            => "Status sebelumnya",
    "source"          => "Sumber"
  }.freeze

  def audit_action_label(action)
    AUDIT_ACTION_LABELS.fetch(action)
  end

  def audit_detail_lines(log)
    details = log.details
    lines = []
    lines << "Nominal #{rupiah(details['amount'])}" if details["amount"]
    AUDIT_DETAIL_LABELS.each do |key, label|
      lines << "#{label}: #{details[key]}" if details[key].present?
    end
    lines
  end
end
