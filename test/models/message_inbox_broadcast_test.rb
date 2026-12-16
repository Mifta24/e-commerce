require "test_helper"
require "turbo/broadcastable/test_helper"

# Chat stage 2, step 4: every new message also updates the admins' shared inbox in real time.
class MessageInboxBroadcastTest < ActiveSupport::TestCase
  include Turbo::Broadcastable::TestHelper

  INBOX = "admin_inbox".freeze

  setup do
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @budi = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @conversation = Conversation.for_user(@budi)
  end

  test "a new message is broadcast once to the admin inbox" do
    assert_broadcasts INBOX, 1 do
      @conversation.messages.create!(user: @budi, body: "Halo toko")
    end
  end

  test "the first message clears the empty state and updates the inbox count" do
    Conversation.for_user(User.create!(name: "Sari", email_address: "sari@example.com", password: "password"))

    broadcasts = capture_turbo_stream_broadcasts(INBOX) do
      @conversation.messages.create!(user: @budi, body: "Halo toko")
    end

    assert_equal [ [ "prepend", "conversations" ], [ "remove", "conversations_empty" ], [ "update", "conversation_count" ] ],
                 broadcasts.map { |stream| [ stream["action"], stream["target"] ] }
    assert_equal "1", broadcasts.last.at_css("template").text.strip
  end

  test "the broadcast puts the conversation row at the top of the inbox list" do
    broadcasts = capture_turbo_stream_broadcasts(INBOX) do
      @conversation.messages.create!(user: @budi, body: "Halo toko")
    end

    assert_equal "prepend", broadcasts.first["action"]
    assert_equal "conversations", broadcasts.first["target"]
  end

  test "the row has the id of the conversation, so Turbo replaces the old row instead of duplicating it" do
    broadcasts = capture_turbo_stream_broadcasts(INBOX) do
      @conversation.messages.create!(user: @budi, body: "Halo toko")
    end

    assert_includes broadcasts.first.to_html, %(id="conversation_#{@conversation.id}")
  end

  test "the row links to the conversation and names the buyer" do
    broadcasts = capture_turbo_stream_broadcasts(INBOX) do
      @conversation.messages.create!(user: @budi, body: "Halo toko")
    end

    row = Nokogiri::HTML.fragment(broadcasts.first.to_html)
    assert_equal Rails.application.routes.url_helpers.admin_conversation_path(@conversation),
                 row.at_css("a.list-card")["href"]
    assert_includes row.text, "Budi Pembeli"
  end

  test "the row shows how many buyer messages are still unread" do
    @conversation.messages.create!(user: @budi, body: "pesan pertama")

    broadcasts = capture_turbo_stream_broadcasts(INBOX) do
      @conversation.messages.create!(user: @budi, body: "pesan kedua")
    end

    badge = Nokogiri::HTML.fragment(broadcasts.first.to_html).at_css(".badge")
    assert_equal "2", badge.at_css('[aria-hidden="true"]').text.strip
    assert_equal "2 pesan belum dibaca", badge.at_css(".visually-hidden").text.strip
  end

  test "an admin reply also moves the row up, without a badge when nothing is unread" do
    @conversation.messages.create!(user: @budi, body: "sudah dibaca", read_at: 1.minute.ago)

    broadcasts = capture_turbo_stream_broadcasts(INBOX) do
      @conversation.messages.create!(user: @admin, body: "balasan toko")
    end

    assert_equal "1", broadcasts.last.at_css("template").text.strip
    assert_nil Nokogiri::HTML.fragment(broadcasts.first.to_html).at_css(".badge")
  end

  test "the inbox row shows the time of the message that was just sent" do
    broadcasts = capture_turbo_stream_broadcasts(INBOX) do
      @message = @conversation.messages.create!(user: @budi, body: "Halo toko")
    end

    assert_includes broadcasts.first.to_html, @message.created_at.strftime("%d-%m-%Y %H:%M")
  end

  # guards: these pass before the feature exists and must keep passing
  test "a message that fails to save is not broadcast to the inbox" do
    assert_no_turbo_stream_broadcasts INBOX do
      @conversation.messages.create(user: @budi, body: "")
    end
  end

  test "a broken cable server never stops a message from being sent" do
    ActionCable.server.define_singleton_method(:broadcast) { |*| raise Errno::ECONNREFUSED }

    assert_difference "Message.count", 1 do
      @conversation.messages.create!(user: @budi, body: "tetap terkirim")
    end
  ensure
    ActionCable.server.singleton_class.remove_method(:broadcast) if ActionCable.server.singleton_methods.include?(:broadcast)
  end
end
