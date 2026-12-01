require "test_helper"

class ReturnsConfigTest < ActiveSupport::TestCase
  test "jendela retur, batas kirim balik, dan penyelesaian otomatis bawaannya 7 hari" do
    konfigurasi = Rails.configuration.x.returns

    assert_equal 7, konfigurasi.window_days
    assert_equal 7, konfigurasi.ship_back_days
    assert_equal 7, konfigurasi.auto_complete_days
  end

  test "semua nilainya Integer, bukan String dari ENV" do
    konfigurasi = Rails.configuration.x.returns

    assert_kind_of Integer, konfigurasi.window_days
    assert_kind_of Integer, konfigurasi.ship_back_days
    assert_kind_of Integer, konfigurasi.auto_complete_days
  end
end
