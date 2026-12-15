require "test_helper"

# Chat stage 2: which messages are still unread, and how they get marked as read
class ChatUnreadTest < ActiveSupport::TestCase
  setup do
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @budi = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @sari = User.create!(name: "Sari Pembeli", email_address: "sari@example.com", password: "password")
    @chat_budi = Conversation.for_user(@budi)
    @chat_sari = Conversation.for_user(@sari)

    @from_budi = @chat_budi.messages.create!(user: @budi, body: "Halo toko")
    @from_sari = @chat_sari.messages.create!(user: @sari, body: "Stok ada?")
    @to_budi = @chat_budi.messages.create!(user: @admin, body: "Halo Budi")
  end

  # --- Message.unread_for(viewer) ---

  test "an admin has unread messages from every buyer, but none from the store itself" do
    assert_equal [ @from_budi, @from_sari ], Message.unread_for(@admin).order(:id).to_a
  end

  test "a buyer only has unread store replies from their own conversation" do
    assert_equal [ @to_budi ], Message.unread_for(@budi).to_a
    assert_empty Message.unread_for(@sari)
  end

  test "a message that was already read is not counted" do
    @from_budi.update!(read_at: 1.hour.ago)

    assert_equal [ @from_sari ], Message.unread_for(@admin).to_a
  end

  test "a store reply the buyer already read is not counted" do
    @to_budi.update!(read_at: 1.hour.ago)

    assert_empty Message.unread_for(@budi)
  end

  # all admins share one inbox: a colleague's reply is for the buyer to read, not for another admin
  test "a reply from another admin is neither unread for an admin nor marked by one" do
    other_admin = User.create!(name: "Admin Dua", email_address: "admin2@example.com", password: "password", role: :admin)
    from_colleague = @chat_budi.messages.create!(user: other_admin, body: "Saya bantu ya")

    assert_not_includes Message.unread_for(@admin), from_colleague

    @chat_budi.mark_read_by(@admin)

    assert_nil from_colleague.reload.read_at
  end

  # --- Conversation#mark_read_by(viewer) ---

  test "an admin opening a conversation marks only that buyer's messages as read" do
    @chat_budi.mark_read_by(@admin)

    assert_not_nil @from_budi.reload.read_at
    assert_nil @from_sari.reload.read_at, "another conversation must stay unread"
    assert_nil @to_budi.reload.read_at, "the store's own reply is for the buyer to read"
  end

  test "a buyer opening the chat marks only the store's replies as read" do
    @chat_budi.mark_read_by(@budi)

    assert_not_nil @to_budi.reload.read_at
    assert_nil @from_budi.reload.read_at, "the buyer's own message is for the store to read"
  end

  test "marking again keeps the time of the first reading" do
    @from_budi.update!(read_at: 1.day.ago)

    assert_no_changes -> { @from_budi.reload.read_at } do
      @chat_budi.mark_read_by(@admin)
    end
  end

  test "another buyer cannot mark messages in a conversation that is not theirs" do
    @chat_budi.mark_read_by(@sari)

    assert_nil @to_budi.reload.read_at
    assert_nil @from_budi.reload.read_at
  end
end
