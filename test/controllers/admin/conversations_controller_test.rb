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
    assert_select "#chat-error[aria-live=polite]"
    assert_select "label[for=message_body]", text: "Pesan"
    assert_select "textarea#message_body"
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

    assert_select "#message_#{message.id} img.bubble-photo[src=?]", message_photo_path(message, size: "small")
    assert_not_includes response.body, "rails/active_storage"
    assert_select "input[type=file][name=?]", "message[photo]"
  end

  # --- unread markers (stage 2) ---
  test "opening a conversation marks that buyer's messages as read, not the other conversations" do
    from_budi = @chat_budi.messages.first
    from_sari = @chat_sari.messages.first
    sign_in_as @admin

    get admin_conversation_path(@chat_budi)

    assert_not_nil from_budi.reload.read_at
    assert_nil from_sari.reload.read_at
  end

  test "opening a conversation does not mark the store's own replies as read" do
    reply = @chat_budi.messages.create!(user: @admin, body: "balasan toko")
    sign_in_as @admin

    get admin_conversation_path(@chat_budi)

    assert_nil reply.reload.read_at, "that reply is for the buyer to read"
  end

  test "the inbox list does not mark anything as read" do
    sign_in_as @admin

    get admin_conversations_path

    assert_empty Message.where.not(read_at: nil)
  end

  # --- live inbox (stage 2, step 4) ---
  test "the inbox page subscribes to the shared admin inbox stream" do
    sign_in_as @admin

    get admin_conversations_path

    streams = css_select("turbo-cable-stream-source").map { |source| Turbo::StreamsChannel.verified_stream_name(source["signed-stream-name"]) }
    assert_includes streams, "admin_inbox"
  end

  test "conversation rows sit inside the list that live rows are added to, each with its own id" do
    sign_in_as @admin

    get admin_conversations_path

    assert_select "#conversations #conversation_#{@chat_budi.id}"
    assert_select "#conversations #conversation_#{@chat_sari.id}"
    assert_select "#conversations_empty", count: 0
  end

  test "an empty inbox still renders the target for the first live conversation" do
    @chat_budi.destroy!
    @chat_sari.destroy!
    sign_in_as @admin

    get admin_conversations_path

    assert_response :success
    assert_select "#conversations", count: 1
    assert_select "#conversations a", count: 0
    assert_select "#conversation_count", text: "0"
    assert_select "#conversations_empty", text: /Belum ada pesan masuk/
  end

  # ---- inbox pagination (Week 21, Day 3): an inbox with thousands of buyers must not load them all ----

  # `count` more buyers, each with one unread message, all in the same instant on purpose: the order
  # between them can only come from a tie-breaker (a page boundary must never repeat or skip a chat)
  def add_inbox_conversations(count)
    freeze_time do
      count.times do |i|
        buyer = User.create!(name: "Pembeli #{User.count}-#{i}", email_address: "p#{User.count}-#{i}@example.com", password: "password")
        Conversation.for_user(buyer).messages.create!(user: buyer, body: "halo")
      end
    end
  end

  def inbox_links
    css_select("#conversations a.conversation-card").map { |link| link["href"] }
  end

  # names of the streams the page listens to (the admin layout has its own, so count by name, not by element)
  def subscribed_streams
    css_select("turbo-cable-stream-source").map { |source| Turbo::StreamsChannel.verified_stream_name(source["signed-stream-name"]) }
  end

  test "inbox shows 20 conversations per page" do
    add_inbox_conversations(23) # plus the 2 from setup: 25 in total
    sign_in_as @admin

    get admin_conversations_path
    assert_response :success
    assert_equal 20, inbox_links.size

    get admin_conversations_path(page: 2)
    assert_equal 5, inbox_links.size
  end

  test "inbox links to the next page only when there is one" do
    sign_in_as @admin
    get admin_conversations_path
    assert_select "a[href=?]", admin_conversations_path(page: 2), count: 0

    add_inbox_conversations(19) # 21 in total
    get admin_conversations_path
    assert_select "a[href=?]", admin_conversations_path(page: 2)
  end

  test "inbox keeps newest first across pages without repeating a conversation" do
    add_inbox_conversations(23)
    sign_in_as @admin
    expected = Conversation.with_messages.order(last_message_at: :desc, id: :desc).map { |conversation| admin_conversation_path(conversation) }

    get admin_conversations_path
    first_page = inbox_links
    get admin_conversations_path(page: 2)
    second_page = inbox_links

    assert_equal expected, first_page + second_page
    assert_equal 25, (first_page + second_page).uniq.size, "a conversation appeared twice or went missing"
  end

  test "inbox header counts all conversations, not just the ones on this page" do
    add_inbox_conversations(23)
    sign_in_as @admin

    get admin_conversations_path

    assert_select "#conversation_count", text: "25"
  end

  test "inbox shows the unread badge of the conversations on page 2 too" do
    add_inbox_conversations(23)
    sign_in_as @admin

    get admin_conversations_path(page: 2)

    assert_select "#conversations .badge.text-bg-danger", minimum: 1
  end

  # DESIGN CHOICE: new chats are pushed to the TOP of the list as they arrive. That is right on page 1 and
  # wrong on page 2 (a new chat would appear in the middle of older ones), so only page 1 listens.
  # If you decide otherwise, change or delete this test.
  test "only the first page of the inbox subscribes to live updates" do
    add_inbox_conversations(23)
    sign_in_as @admin

    get admin_conversations_path
    assert_includes subscribed_streams, "admin_inbox"

    get admin_conversations_path(page: 2)
    assert_not_includes subscribed_streams, "admin_inbox"
  end
end
