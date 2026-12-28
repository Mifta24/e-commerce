module AuditLogsHelper
  # The sentence is built when it is shown (not stored), like notification_text.
  # fetch raises KeyError for an unknown action, so a forgotten label is noticed by the test, not by an admin.
  AUDIT_ACTION_LABELS = {
    "payment.confirmed" => "Pembayaran dikonfirmasi",
    "payment.rejected"  => "Pembayaran ditolak",
    "payment.settled"   => "Pembayaran lunas (gateway)",
    "payment.received_late" => "Pembayaran diterima terlambat",
    "payment.flagged"   => "Pembayaran ditandai",
    "order.shipped"     => "Pesanan dikirim",
    "order.delivered"   => "Pesanan sampai",
    "order.completed"   => "Pesanan selesai",
    "order.canceled"    => "Pesanan dibatalkan",
    "refund.requested"  => "Refund diminta",
    "refund.completed"  => "Refund ditransfer admin",
    "refund.succeeded"  => "Refund berhasil (gateway)",
    "refund.failed"     => "Refund gagal (gateway)",
    "refund.account_submitted" => "Rekening refund diisi",
    "refund.account_changed"   => "Rekening refund diubah",
    "return.approved"      => "Retur disetujui",
    "return.rejected"      => "Retur ditolak",
    "return.accepted"      => "Barang retur diterima",
    "return.item_rejected" => "Barang retur tidak layak",
    "return.not_received"  => "Barang retur tidak sampai",
    "product.created"   => "Produk dibuat",
    "product.updated"   => "Produk diubah",
    "product.deleted"   => "Produk dihapus",
    "comment.hidden"            => "Komentar disembunyikan",
    "comment.restored"          => "Komentar ditampilkan lagi",
    "comment.reports_dismissed" => "Laporan komentar diabaikan",
    "rating.hidden"             => "Ulasan disembunyikan",
    "rating.restored"           => "Ulasan ditampilkan lagi",
    "user.muted"                => "Pelanggan dibisukan",
    "user.unmuted"               => "Bisu pelanggan dibuka",
    "admin.signed_in"           => "Admin masuk",
    "user.password_changed"     => "Kata sandi diubah",
    "user.password_reset"       => "Kata sandi direset",
    "category.created"          => "Kategori dibuat",
    "category.updated"          => "Kategori diubah",
    "category.deleted"          => "Kategori dihapus"
  }.freeze

  AUDIT_OBJECT_LABELS = {
    "Order"         => "Pesanan",
    "Payment"       => "Pembayaran",
    "Refund"        => "Refund",
    "ReturnRequest" => "Retur",
    "Product"       => "Produk",
    "Category"      => "Kategori",
    "Comment"       => "Komentar",
    "Rating"        => "Ulasan",
    "User"          => "Pengguna"
  }.freeze

  # Names of the fields that appear in details["changes"] ({ "price" => [old, new] }).
  AUDIT_FIELD_LABELS = { "name" => "Nama", "price" => "Harga", "stock" => "Stok" }.freeze

  # The facts worth showing for an entry, as plain strings (the view escapes them).
  # Only known keys are shown, so a new key in details never appears by accident.
  AUDIT_DETAIL_LABELS = {
    "reason"          => "Alasan",
    "note"            => "Catatan",
    "courier"         => "Kurir",
    "tracking_number" => "Resi",
    "from"            => "Status sebelumnya",
    "source"          => "Sumber",
    "name"            => "Produk",
    "reports"         => "Laporan ditutup",
    "comment_id"      => "Komentar",
    "products"        => "Produk kehilangan kategori"
  }.freeze

  def audit_action_label(action)
    AUDIT_ACTION_LABELS.fetch(action)
  end

  def audit_object_label(type)
    AUDIT_OBJECT_LABELS.fetch(type)
  end

  def audit_detail_lines(log)
    details = log.details
    lines = []
    lines << "Nominal #{rupiah(details['amount'])}" if details["amount"]
    # a flagged payment: what the gateway reported (the line above is what it should have been)
    lines << "Diterima dari gateway: #{rupiah(details['received'])}" if details["received"]
    AUDIT_DETAIL_LABELS.each do |key, label|
      lines << "#{label}: #{details[key]}" if details[key].present?
    end
    lines.concat(audit_change_lines(details["changes"]))
  end

  private

  # { "price" => [80000, 95000] } -> [ "Harga: Rp80.000 → Rp95.000" ]. Only known fields are shown.
  def audit_change_lines(changes)
    return [] unless changes.is_a?(Hash)

    AUDIT_FIELD_LABELS.filter_map do |field, label|
      next unless changes[field].is_a?(Array)

      old_value, new_value = changes[field]
      "#{label}: #{audit_field_value(field, old_value)} → #{audit_field_value(field, new_value)}"
    end
  end

  def audit_field_value(field, value)
    return "-" if value.nil?

    field == "price" ? rupiah(value) : value.to_s
  end
end
