require "test_helper"

# Chat stage 2, step 3: unread badges on the buyer's navbar, the admin sidebar and the admin inbox rows.
# The badge is drawn when the page loads (not live).
class ChatUnreadBadgesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @budi = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @sari = User.create!(name: "Sari Pembeli", email_address: "sari@example.com", password: "password")
    @chat_budi = Conversation.for_user(@budi)
    @chat_sari = Conversation.for_user(@sari)
  end

  # --- buyer: the Chat icon in the navbar ---

  test "the buyer's Chat icon shows how many store replies are unread" do
    2.times { |n| @chat_budi.messages.create!(user: @admin, body: "balasan #{n}") }
    sign_in_as @budi

    get root_path

    assert_select "a[title=Chat] .nav-badge", text: "2"
  end

  test "the buyer's Chat icon has no badge when everything is read" do
    @chat_budi.messages.create!(user: @admin, body: "sudah dibaca", read_at: 1.minute.ago)
    sign_in_as @budi

    get root_path

    assert_select "a[title=Chat] .nav-badge", false
  end

  test "the buyer's own messages and other buyers' chats are not counted" do
    @chat_budi.messages.create!(user: @budi, body: "pesan saya sendiri")
    @chat_sari.messages.create!(user: @admin, body: "balasan untuk sari")
    sign_in_as @budi

    get root_path

    assert_select "a[title=Chat] .nav-badge", false
  end

  test "opening the chat page itself shows no badge, because the replies are read before the page is drawn" do
    @chat_budi.messages.create!(user: @admin, body: "balasan")
    sign_in_as @budi

    get conversation_path

    assert_select "a[title=Chat] .nav-badge", false
  end

  test "a guest sees the Chat icon without a badge and without an error" do
    get root_path

    assert_response :success
    assert_select "a[title=Chat]"
    assert_select "a[title=Chat] .nav-badge", false
  end

  # --- admin: the Chat item in the sidebar ---

  test "the admin sidebar shows the number of unread buyer messages across all conversations" do
    @chat_budi.messages.create!(user: @budi, body: "pesan 1")
    @chat_budi.messages.create!(user: @budi, body: "pesan 2")
    @chat_sari.messages.create!(user: @sari, body: "pesan 3")
    sign_in_as @admin

    get admin_root_path

    assert_select "nav.admin-nav a[href=?] .badge", admin_conversations_path, text: "3"
  end

  test "the admin sidebar has no chat badge when every buyer message is read" do
    @chat_budi.messages.create!(user: @budi, body: "sudah dibaca", read_at: 1.minute.ago)
    sign_in_as @admin

    get admin_root_path

    assert_select "nav.admin-nav a[href=?] .badge", admin_conversations_path, false
  end

  test "the sidebar badge on a conversation page already excludes the conversation being opened" do
    @chat_budi.messages.create!(user: @budi, body: "dari budi")
    @chat_sari.messages.create!(user: @sari, body: "dari sari")
    sign_in_as @admin

    get admin_conversation_path(@chat_budi)

    assert_select "nav.admin-nav a[href=?] .badge", admin_conversations_path, text: "1"
  end

  # --- admin: one row per conversation in the inbox ---

  test "the inbox marks each conversation with its own unread count" do
    @chat_budi.messages.create!(user: @budi, body: "sudah dibaca", read_at: 1.minute.ago)
    2.times { |n| @chat_sari.messages.create!(user: @sari, body: "belum dibaca #{n}") }
    sign_in_as @admin

    get admin_conversations_path

    assert_select 'a[href=?] .badge [aria-hidden="true"]', admin_conversation_path(@chat_sari), text: "2"
    assert_select "a[href=?] .badge .visually-hidden", admin_conversation_path(@chat_sari), text: "2 pesan belum dibaca"
    assert_select "a[href=?] .badge", admin_conversation_path(@chat_budi), false
  end
end
