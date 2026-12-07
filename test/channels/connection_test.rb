require "test_helper"

# WebSocket gatekeeper: only users with a login session may connect
class ApplicationCable::ConnectionTest < ActionCable::Connection::TestCase
  setup do
    @buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
  end

  test "rejected without a session cookie" do
    assert_reject_connection { connect }
  end

  test "rejected when the session has been deleted (logout)" do
    user_session = @buyer.sessions.create!
    cookies.signed[:session_id] = user_session.id
    user_session.destroy!

    assert_reject_connection { connect }
  end

  test "connects as the user who owns the session" do
    cookies.signed[:session_id] = @buyer.sessions.create!.id

    connect

    assert_equal @buyer, connection.current_user
  end
end
