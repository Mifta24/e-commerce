require "test_helper"

class ReturnRequestsHelperTest < ActionView::TestCase
  LABEL = {
    "requested"     => "Menunggu persetujuan",
    "approved"      => "Disetujui",
    "shipped_back"  => "Barang dikirim balik",
    "accepted"      => "Diterima, dana dikembalikan",
    "rejected"      => "Ditolak",
    "item_rejected" => "Barang tidak layak",
    "expired"       => "Kedaluwarsa",
    "canceled"      => "Dibatalkan",
    "not_received"  => "Barang tidak sampai"
  }.freeze

  test "setiap status punya badge dengan label yang benar" do
    assert_equal LABEL.keys.sort, ReturnRequest.statuses.keys.sort, "tabel label tes harus mencakup semua status"

    ReturnRequest.statuses.each_key do |status|
      badge = return_request_status_badge(ReturnRequest.new(status: status))

      assert_includes badge, LABEL.fetch(status), "label #{status}"
      assert_includes badge, "badge"
    end
  end
end
