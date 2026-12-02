require "test_helper"

class RecurringConfigTest < ActiveSupport::TestCase
  test "penyelesaian otomatis pesanan dikirim dijadwalkan tiap jam di production" do
    entri = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production").values
                .select { |tugas| tugas["class"] == "AutoCompleteShippedOrdersJob" }

    assert_equal 1, entri.size
    assert_equal "every hour", entri.first["schedule"]
  end

  test "kedaluwarsa permintaan retur dijadwalkan tiap jam di production" do
    entri = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production").values
                .select { |tugas| tugas["class"] == "ExpireReturnRequestsJob" }

    assert_equal 1, entri.size
    assert_equal "every hour", entri.first["schedule"]
  end
end
