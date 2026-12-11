module OrdersHelper
  # Badge text and color for each status
  ORDER_STATUS = {
    "pending"   => { label: "Menunggu pembayaran", color: "warning" },
    "paid"      => { label: "Pembayaran Sukses",             color: "info" },
    "shipped"   => { label: "Dikirim",             color: "primary" },
    "delivered" => { label: "Diterima",            color: "light" },
    "completed" => { label: "Selesai",             color: "success" },
    "canceled"  => { label: "Dibatalkan",          color: "secondary" },
    "returned"  => { label: "Dikembalikan",        color: "dark" }
  }.freeze

  PAYMENT_STATUS = {
    "submitted" => { label: "Menunggu verifikasi", color: "warning" },
    "confirmed" => { label: "Dikonfirmasi",        color: "success" },
    "rejected"  => { label: "Ditolak",             color: "danger" },
    "waiting"  => { label: "Menunggu pembayaran", color: "warning" },
    "failed"   => { label: "Gagal",               color: "danger" },
    "expired"  => { label: "Kedaluwarsa",         color: "secondary" },
    "canceled" => { label: "Dibatalkan",          color: "secondary" }
  }.freeze

  def order_status_label(status)
    ORDER_STATUS.fetch(status.to_s)[:label]
  end

  def order_status_badge(order)
    style = ORDER_STATUS.fetch(order.status)
    tag.span(style[:label], class: "badge text-bg-#{style[:color]}")
  end

  def payment_status_badge(payment)
    style = PAYMENT_STATUS.fetch(payment.status)
    tag.span(style[:label], class: "badge text-bg-#{style[:color]}")
  end

  def order_status_badge(order)
    # payment proof was submitted but not yet reviewed by an admin: the status is still pending in the database
    return tag.span("Menunggu verifikasi", class: "badge text-bg-warning") if order.awaiting_verification?

    style = ORDER_STATUS.fetch(order.status)
    tag.span(style[:label], class: "badge text-bg-#{style[:color]}")
  end
end
