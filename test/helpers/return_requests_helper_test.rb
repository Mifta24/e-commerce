require "test_helper"

class ReturnRequestsHelperTest < ActionView::TestCase
  LABELS = {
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

  test "every status has a badge with the correct label" do
    assert_equal LABELS.keys.sort, ReturnRequest.statuses.keys.sort, "the test label table must cover every status"

    ReturnRequest.statuses.each_key do |status|
      badge = return_request_status_badge(ReturnRequest.new(status: status))

      assert_includes badge, LABELS.fetch(status), "label for #{status}"
      assert_includes badge, "badge"
    end
  end
end
