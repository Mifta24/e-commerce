require "test_helper"

# Penjaga pintu WebSocket: hanya yang punya sesi login boleh tersambung
class ApplicationCable::ConnectionTest < ActionCable::Connection::TestCase
  setup do
    @pembeli = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
  end

  test "ditolak tanpa cookie sesi" do
    assert_reject_connection { connect }
  end

  test "ditolak kalau sesinya sudah dihapus (logout)" do
    sesi = @pembeli.sessions.create!
    cookies.signed[:session_id] = sesi.id
    sesi.destroy!

    assert_reject_connection { connect }
  end

  test "tersambung sebagai user pemilik sesi" do
    cookies.signed[:session_id] = @pembeli.sessions.create!.id

    connect

    assert_equal @pembeli, connection.current_user
  end
end
