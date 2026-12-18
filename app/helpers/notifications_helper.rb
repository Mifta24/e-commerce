module NotificationsHelper
  ADMIN_KINDS = %w[payment_submitted return_submitted refund_account_submitted payment_amount_mismatch].freeze

  # Every notification is ultimately about one order.
  def notification_order(notification)
    record = notification.notifiable
    record.is_a?(Order) ? record : record.order
  end

  # The sentence is built when it is shown (not stored), so improving a sentence also fixes old notifications.
  def notification_text(notification)
    order = notification_order(notification)
    invoice = notification_order(notification).invoice_number
    case notification.kind
    when "order_created"        then "Pesanan #{invoice} berhasil dibuat."
    when "order_shipped"        then "Pesanan #{invoice} sudah dikirim."
    when "order_delivered" then "Pesanan #{invoice} sudah sampai. Selesaikan pesanan atau ajukan pengembalian sebelum #{order.return_deadline.strftime('%d-%m-%Y')}."
    when "payment_submitted"    then "Bukti pembayaran baru untuk pesanan #{invoice} menunggu verifikasi."
    when "payment_confirmed"    then "Pembayaran pesanan #{invoice} sudah dikonfirmasi."
    when "payment_rejected"     then "Pembayaran pesanan #{invoice} ditolak."
    when "return_submitted"     then "Permintaan pengembalian baru untuk pesanan #{invoice}."
    when "return_approved"      then "Permintaan pengembalian pesanan #{invoice} disetujui. Silakan kirim barangnya kembali."
    when "return_rejected"      then "Permintaan pengembalian pesanan #{invoice} ditolak."
    when "return_accepted"      then "Barang retur pesanan #{invoice} diterima. Dana akan dikembalikan."
    when "return_item_rejected" then "Barang retur pesanan #{invoice} tidak dapat diterima."
    when "return_not_received"  then "Barang retur pesanan #{invoice} tidak kami terima."
    when "refund_succeeded"     then "Dana untuk pesanan #{invoice} sudah dikembalikan."
    when "refund_account_needed" then "Dana pesanan #{invoice} akan dikembalikan lewat transfer. Isi rekening tujuan refund."
    when "refund_account_submitted" then "Pelanggan sudah mengisi rekening tujuan refund untuk pesanan #{invoice}."
    when "unpaid_reminder"      then "Pesanan #{invoice} belum dibayar. Harap selesaikan pembayaran sebelum waktu habis."
    when "order_auto_canceled"  then "Pesanan #{invoice} secara otomatis dibatalkan karena tidak dibayar."
    when "payment_amount_mismatch" then "Pembayaran pesanan #{invoice} tidak sesuai jumlah yang diminta."
    else raise ArgumentError, "unknown notification kind: #{notification.kind}"
    end
  end

  # Admin notifications open the admin order page; customer notifications open the customer's order page.
  def notification_target_path(notification)
   order   = notification_order(notification)
    ADMIN_KINDS.include?(notification.kind) ? admin_order_path(order) : order_path(order)
  end
end
