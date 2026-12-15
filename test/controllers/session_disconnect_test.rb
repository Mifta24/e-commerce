require "test_helper"

# Ending a session must also close the live (WebSocket) connections of that user,
# otherwise an already open tab keeps receiving private chat messages.
class SessionDisconnectTest < ActionDispatch::IntegrationTest
  include ActionCable::TestHelper

  # reconnect: true lets devices with a session that is still valid come back on their own
  DISCONNECT = { type: "disconnect", reconnect: true }.freeze

  setup do
    @budi = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    # the channel Action Cable listens on for orders about one user's connections
    @internal_channel = "action_cable/#{@budi.to_gid_param}"
  end

  test "logout disconnects the user's live connections" do
    sign_in_as @budi

    assert_broadcast_on(@internal_channel, DISCONNECT) do
      delete session_path
    end
  end

  test "changing the password disconnects when other devices are signed out" do
    @budi.sessions.create! # another device
    sign_in_as @budi

    assert_broadcast_on(@internal_channel, DISCONNECT) do
      patch password_change_path, params: {
        current_password: "password",
        user: { password: "rahasia-baru", password_confirmation: "rahasia-baru" }
      }
    end
  end

  test "resetting the password disconnects the user's live connections" do
    @budi.sessions.create!

    assert_broadcast_on(@internal_channel, DISCONNECT) do
      put password_path(@budi.password_reset_token), params: { password: "rahasia-baru", password_confirmation: "rahasia-baru" }
    end
  end

  # guard: the cable server (Redis) being down must never stop someone from logging out
  test "logout still works when the cable server is down" do
    sign_in_as @budi
    ActionCable.server.define_singleton_method(:broadcast) { |*| raise Errno::ECONNREFUSED }

    delete session_path

    assert_redirected_to new_session_path
    assert_equal 0, @budi.sessions.count
  ensure
    ActionCable.server.singleton_class.remove_method(:broadcast) if ActionCable.server.singleton_methods.include?(:broadcast)
  end
end
