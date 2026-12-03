require "test_helper"

class Admin::ConversationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @budi = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @sari = User.create!(name: "Sari Pembeli", email_address: "sari@example.com", password: "password")

    @chat_budi = Conversation.untuk(@budi)
    @chat_budi.messages.create!(user: @budi, body: "pesan lama dari budi", created_at: 2.hours.ago)
    @chat_sari = Conversation.untuk(@sari)
    @chat_sari.messages.create!(user: @sari, body: "pesan baru dari sari", created_at: 1.minute.ago)
  end

  test "inbox mengurutkan percakapan dari pesan terbaru" do
    sign_in_as @admin

    get admin_conversations_path

    assert_response :success
    tautan = css_select("a[href^='/admin/conversations/']").map { |a| a["href"] }.uniq
    assert_equal [ admin_conversation_path(@chat_sari), admin_conversation_path(@chat_budi) ], tautan
  end

  test "inbox tidak menampilkan percakapan yang belum punya pesan" do
    kosong = Conversation.untuk(User.create!(name: "Kosong Pembeli", email_address: "kosong@example.com", password: "password"))
    sign_in_as @admin

    get admin_conversations_path

    assert_select "a[href=?]", admin_conversation_path(kosong), false
  end

  test "halaman percakapan menampilkan hanya pesan pembeli itu beserta identitasnya" do
    sign_in_as @admin

    get admin_conversation_path(@chat_budi)

    assert_response :success
    assert_select "[data-viewer=admin] #messages", text: /pesan lama dari budi/
    assert_not_includes response.body, "pesan baru dari sari"
    assert_includes response.body, "budi@example.com"
    assert_select "a[href=?]", admin_customer_path(@budi)
    assert_select "form[action=?]", admin_conversation_messages_path(@chat_budi)
  end

  test "pembeli biasa ditolak dari inbox dan percakapan" do
    sign_in_as @budi

    get admin_conversations_path
    assert_redirected_to root_path

    get admin_conversation_path(@chat_sari)
    assert_redirected_to root_path
  end

  test "tamu diarahkan ke login" do
    get admin_conversations_path

    assert_redirected_to new_session_path
  end

  test "admin yang membuka chat pembeli dialihkan ke inbox" do
    sign_in_as @admin

    assert_no_difference "Conversation.count" do
      get conversation_path
    end

    assert_redirected_to admin_conversations_path
  end

  # --- real-time ---
  test "halaman admin berlangganan stream percakapan yang dibuka saja" do
    sign_in_as @admin

    get admin_conversation_path(@chat_budi)

    assert_select "turbo-cable-stream-source[signed-stream-name=?]", Turbo::StreamsChannel.signed_stream_name(@chat_budi)
    assert_select "turbo-cable-stream-source", 1
    assert_select "[data-controller=chat] #messages[data-chat-target=daftar]"
    assert_select "[data-controller=chat] form[data-chat-target=form][data-action*=?]", "turbo:submit-end->chat#reset"
  end
end
