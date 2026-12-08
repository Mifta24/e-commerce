require "test_helper"

class Admin::ConversationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @budi = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @sari = User.create!(name: "Sari Pembeli", email_address: "sari@example.com", password: "password")

    @chat_budi = Conversation.for_user(@budi)
    @chat_budi.messages.create!(user: @budi, body: "pesan lama dari budi", created_at: 2.hours.ago)
    @chat_sari = Conversation.for_user(@sari)
    @chat_sari.messages.create!(user: @sari, body: "pesan baru dari sari", created_at: 1.minute.ago)
  end

  test "inbox sorts conversations by most recent message" do
    sign_in_as @admin

    get admin_conversations_path

    assert_response :success
    links = css_select("a[href^='/admin/conversations/']").map { |a| a["href"] }.uniq
    assert_equal [ admin_conversation_path(@chat_sari), admin_conversation_path(@chat_budi) ], links
  end

  test "inbox does not show conversations without messages" do
    empty_conversation = Conversation.for_user(User.create!(name: "Kosong Pembeli", email_address: "kosong@example.com", password: "password"))
    sign_in_as @admin

    get admin_conversations_path

    assert_select "a[href=?]", admin_conversation_path(empty_conversation), false
  end

  test "conversation page shows only that buyer's messages along with their identity" do
    sign_in_as @admin

    get admin_conversation_path(@chat_budi)

    assert_response :success
    assert_select "[data-viewer=admin] #messages", text: /pesan lama dari budi/
    assert_not_includes response.body, "pesan baru dari sari"
    assert_includes response.body, "budi@example.com"
    assert_select "a[href=?]", admin_customer_path(@budi)
    assert_select "form[action=?]", admin_conversation_messages_path(@chat_budi)
  end

  test "regular buyer is denied access to the inbox and conversations" do
    sign_in_as @budi

    get admin_conversations_path
    assert_redirected_to root_path

    get admin_conversation_path(@chat_sari)
    assert_redirected_to root_path
  end

  test "guest is redirected to login" do
    get admin_conversations_path

    assert_redirected_to new_session_path
  end

  test "admin opening the buyer chat is redirected to the inbox" do
    sign_in_as @admin

    assert_no_difference "Conversation.count" do
      get conversation_path
    end

    assert_redirected_to admin_conversations_path
  end

  # --- real-time ---
  test "admin page subscribes only to the stream of the opened conversation" do
    sign_in_as @admin

    get admin_conversation_path(@chat_budi)

    # Exactly two streams: the opened conversation, and the navbar's notification bell (the admin's own).
    streams = css_select("turbo-cable-stream-source").map { |source| source["signed-stream-name"] }
    assert_equal [ Turbo::StreamsChannel.signed_stream_name(@chat_budi),
                   Turbo::StreamsChannel.signed_stream_name([ @admin, :notifications ]) ].sort, streams.sort
    assert_select "[data-controller=chat] #messages[data-chat-target=list]"
    assert_select "[data-controller=chat] form[data-chat-target=form][data-action*=?]", "turbo:submit-end->chat#reset"
  end

  # --- photo attachment ---
  test "admin page shows the buyer's photo through the photo route and has a photo field" do
    message = create_photo_message(conversation: @chat_budi, user: @budi)
    sign_in_as @admin

    get admin_conversation_path(@chat_budi)

    assert_select "#message_#{message.id} img.bubble-photo[src=?]", message_photo_path(message, ukuran: "kecil")
    assert_not_includes response.body, "rails/active_storage"
    assert_select "input[type=file][name=?]", "message[photo]"
  end
end
