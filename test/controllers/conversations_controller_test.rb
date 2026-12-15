require "test_helper"

class ConversationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other_user = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @product = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
  end

  test "guest is redirected to the login page" do
    get conversation_path

    assert_redirected_to new_session_path
  end

  test "signed-in buyer sees the chat and their conversation is created" do
    sign_in_as @buyer

    assert_difference "Conversation.count", 1 do
      get conversation_path
    end

    assert_response :success
    assert_select "h1", text: /Chat dengan toko/
  end

  test "only messages from the user's own conversation are shown" do
    Conversation.for_user(@buyer).messages.create!(user: @buyer, body: "pesan milik budi")
    Conversation.for_user(@other_user).messages.create!(user: @other_user, body: "rahasia pembeli lain")
    sign_in_as @buyer

    get conversation_path

    assert_includes response.body, "pesan milik budi"
    assert_not_includes response.body, "rahasia pembeli lain"
  end

  test "message body containing a script is rendered as text" do
    Conversation.for_user(@buyer).messages.create!(user: @buyer, body: "<script>alert(1)</script>")
    sign_in_as @buyer

    get conversation_path

    assert_select "#messages script", false
    assert_includes response.body, "&lt;script&gt;alert(1)&lt;/script&gt;"
  end

  test "valid product_id shows the product context in the form" do
    sign_in_as @buyer

    get conversation_path(product_id: @product.id)

    assert_select ".chat-context", text: /Tentang: Kemeja Biru/
    assert_select "input[type=hidden][name=product_id][value=?]", @product.id.to_s
  end

  test "buyer's order_id shows the order context with the invoice number" do
    order = create_order(user: @buyer, product: @product)
    sign_in_as @buyer

    get conversation_path(order_id: order.id)

    assert_select ".chat-context", text: /Tentang: Pesanan #{Regexp.escape(order.invoice_number)}/
    assert_select "input[type=hidden][name=order_id][value=?]", order.id.to_s
  end

  test "another user's order_id is ignored" do
    other_order = create_order(user: @other_user, product: @product)
    sign_in_as @buyer

    get conversation_path(order_id: other_order.id)

    assert_response :success
    assert_select ".chat-context", false
    assert_select "input[name=order_id]", false
  end

  test "deleted product context does not break the page" do
    temporary_product = Product.create!(name: "Produk Sementara", price: 1000, stock: 1)
    Conversation.for_user(@buyer).messages.create!(user: @buyer, body: "Masih ada stok?", context: temporary_product)
    temporary_product.destroy!
    sign_in_as @buyer

    get conversation_path

    assert_response :success
    assert_includes response.body, "Masih ada stok?"
    assert_includes response.body, "tidak tersedia"
  end

  # --- real-time ---
  test "page subscribes only to the user's own conversation stream" do
    own_conversation = Conversation.for_user(@buyer)
    other_conversation = Conversation.for_user(@other_user)
    sign_in_as @buyer

    get conversation_path

    # Exactly two streams: this conversation, and the navbar's notification bell (also the user's own).
    streams = css_select("turbo-cable-stream-source").map { |source| source["signed-stream-name"] }
    assert_equal [ Turbo::StreamsChannel.signed_stream_name(own_conversation),
                   Turbo::StreamsChannel.signed_stream_name([ @buyer, :notifications ]) ].sort, streams.sort
    assert_not_includes response.body, Turbo::StreamsChannel.signed_stream_name(other_conversation)
  end

  test "page is wired to the chat Stimulus controller" do
    sign_in_as @buyer

    get conversation_path(product_id: @product.id)

    assert_select "[data-controller=chat] #messages[data-chat-target=list]"
    assert_select "[data-controller=chat] form[data-chat-target=form][data-action*=?]", "turbo:submit-end->chat#reset"
    assert_select "form #chat-error"
    assert_select "#chat-context.chat-context"
    assert_select "form #chat-context-field input[type=hidden][name=product_id]"
  end

  # --- photo attachment ---
  test "a photo message shows a small image linking to the original, without Active Storage addresses" do
    message = create_photo_message(conversation: Conversation.for_user(@buyer), user: @buyer, body: "Ini bukti")
    sign_in_as @buyer

    get conversation_path

    assert_select "#message_#{message.id} a[target=_blank][href=?]", message_photo_path(message) do
      assert_select "img.bubble-photo[src=?]", message_photo_path(message, size: "small")
    end
    assert_not_includes response.body, "rails/active_storage"
  end

  test "a photo-only message has no empty text paragraph" do
    message = create_photo_message(conversation: Conversation.for_user(@buyer), user: @buyer)
    sign_in_as @buyer

    get conversation_path

    assert_select "#message_#{message.id} img.bubble-photo"
    assert_select "#message_#{message.id} p", false
  end

  test "the form can upload a photo and text is no longer required" do
    sign_in_as @buyer

    get conversation_path

    assert_select "form[enctype=?]", "multipart/form-data"
    assert_select "input[type=file][name=?][accept*=?]", "message[photo]", "image/png"
    assert_select "textarea[required]", false
  end

  # --- unread markers (stage 2) ---
  test "opening the chat marks the store's replies as read, but not the buyer's own messages" do
    chat = Conversation.for_user(@buyer)
    admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    own = chat.messages.create!(user: @buyer, body: "pertanyaan saya")
    reply = chat.messages.create!(user: admin, body: "balasan toko")
    sign_in_as @buyer

    get conversation_path

    assert_not_nil reply.reload.read_at
    assert_nil own.reload.read_at, "the store has not read this yet"
  end

  test "opening the chat does not mark another buyer's replies as read" do
    admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    reply_to_sari = Conversation.for_user(@other_user).messages.create!(user: admin, body: "balasan untuk sari")
    sign_in_as @buyer

    get conversation_path

    assert_nil reply_to_sari.reload.read_at
  end

  test "the buyer's chat page never subscribes to the admin inbox stream" do
    sign_in_as @buyer

    get conversation_path

    streams = css_select("turbo-cable-stream-source").map { |source| Turbo::StreamsChannel.verified_stream_name(source["signed-stream-name"]) }
    assert_not_includes streams, "admin_inbox"
  end
end
