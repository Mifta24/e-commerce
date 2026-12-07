module ReturnRequestsHelper
  RETURN_STATUS = {
    "requested"     => { label: "Menunggu persetujuan", color: "warning" },
    "approved"      => { label: "Disetujui", color: "info" },
    "shipped_back"  => { label: "Barang dikirim balik", color: "info" },
    "accepted"      => { label: "Diterima, dana dikembalikan", color: "success" },
    "rejected"      => { label: "Ditolak", color: "danger" },
    "item_rejected" => { label: "Barang tidak layak", color: "danger" },
    "expired"       => { label: "Kedaluwarsa", color: "secondary" },
    "canceled"      => { label: "Dibatalkan", color: "secondary" },
    "not_received"  => { label: "Barang tidak sampai", color: "danger" }
  }.freeze

  def return_request_status_badge(return_request)
    style = RETURN_STATUS.fetch(return_request.status)
    tag.span(style[:label], class: "badge text-bg-#{style[:color]}")
  end
end