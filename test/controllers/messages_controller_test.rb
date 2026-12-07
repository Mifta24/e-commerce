require "test_helper"

class MessagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other_user = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @product = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
  end

  test "guest is redirected to login and no message is created" do
    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "Halo" } }
    end

    assert_redirected_to new_session_path
  end

  test "message is created for the buyer in their own conversation" do
    sign_in_as @buyer

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "Halo toko" } }
    end

    message = Message.last
    assert_equal "Halo toko", message.body
    assert_equal @buyer, message.user
    assert_equal Conversation.find_by(user: @buyer), message.conversation
    assert_redirected_to conversation_path
    assert_nil flash[:alert], "a successful send must not carry an error message"
  end

  test "user_id and conversation_id from the form are ignored" do
    other_conversation = Conversation.for_user(@other_user)
    sign_in_as @buyer

    post conversation_messages_path,
         params: { message: { body: "Halo", user_id: @other_user.id, conversation_id: other_conversation.id } }

    message = Message.last
    assert_equal @buyer, message.user
    assert_equal Conversation.find_by(user: @buyer), message.conversation
    assert_equal 0, other_conversation.messages.count
  end

  test "valid product_id becomes the message context" do
    sign_in_as @buyer

    post conversation_messages_path, params: { message: { body: "Ada ukuran L?" }, product_id: @product.id }

    assert_equal @product, Message.last.context
  end

  test "buyer's order_id becomes the message context" do
    order = create_order(user: @buyer, product: @product)
    sign_in_as @buyer

    post conversation_messages_path, params: { message: { body: "Kapan dikirim?" }, order_id: order.id }

    assert_equal order, Message.last.context
  end

  test "another user's order_id is ignored, the message is still sent without context" do
    other_order = create_order(user: @other_user, product: @product)
    sign_in_as @buyer

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "Halo" }, order_id: other_order.id }
    end

    assert_nil Message.last.context
  end

  test "nonexistent product_id is ignored, the message is still sent without context" do
    sign_in_as @buyer

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "Halo" }, product_id: 0 }
    end

    assert_nil Message.last.context
  end

  test "empty or whitespace-only message is not saved" do
    sign_in_as @buyer

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "   " } }
    end

    assert_redirected_to conversation_path
    assert flash[:alert].present?
  end

  test "message longer than 1000 characters is not saved" do
    sign_in_as @buyer

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "a" * 1001 } }
    end

    assert_redirected_to conversation_path
    assert flash[:alert].present?
  end

  test "missing message parameter is answered with 400, not a server error" do
    sign_in_as @buyer

    post conversation_messages_path

    assert_response :bad_request
  end

  # --- real-time: responses for Turbo ---
  test "sending via turbo_stream shows the bubble to the sender with the same id as the broadcast" do
    sign_in_as @buyer

    post conversation_messages_path, params: { message: { body: "tetap tampil walau koneksi putus" } }, as: :turbo_stream

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_turbo_stream action: "append", target: "messages"
    # the same id makes Turbo replace, not duplicate, the copy from the broadcast
    assert_includes response.body, %(id="message_#{Message.last.id}")
    assert_equal 1, response.body.scan("tetap tampil walau koneksi putus").size
    assert_select "turbo-stream[action=update][target=chat-error]"
  end

  test "successful send via turbo_stream removes the context from the form" do
    sign_in_as @buyer

    post conversation_messages_path, params: { message: { body: "Ada ukuran L?" }, product_id: @product.id }, as: :turbo_stream

    assert_equal @product, Message.last.context
    assert_select "turbo-stream[action=remove][target=chat-context]"
    assert_select "turbo-stream[action=remove][target=chat-context-field]"
  end

  test "failure via turbo_stream is answered with 422 and the reason, context is kept" do
    sign_in_as @buyer

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "  " }, product_id: @product.id }, as: :turbo_stream
    end

    assert_response :unprocessable_content
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream[action=update][target=chat-error]", text: /Pesan atau foto harus diisi/
    assert_select "turbo-stream[action=remove]", false
    assert_select "turbo-stream[action=append]", false
  end

  test "Redis down: the message is still saved and the sender gets no server error" do
    sign_in_as @buyer
    ActionCable.server.define_singleton_method(:broadcast) { |*| raise Errno::ECONNREFUSED }

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "Halo" } }, as: :turbo_stream
    end

    assert_response :success
  ensure
    ActionCable.server.singleton_class.remove_method(:broadcast)
  end

  test "rate-limited send via turbo_stream is answered with 429 in the error box, not a page redirect" do
    sign_in_as @buyer
    # the test cache stores nothing; simulate a count that is already over the limit
    MessagesController.cache_store.define_singleton_method(:increment) { |*, **| 11 }

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "Halo" } }, as: :turbo_stream
    end

    assert_response :too_many_requests
    assert_select "turbo-stream[action=update][target=chat-error]", text: /Terlalu banyak pesan/
  ensure
    MessagesController.cache_store.singleton_class.remove_method(:increment)
  end

  test "rate-limited send without Turbo is still redirected with a warning" do
    sign_in_as @buyer
    MessagesController.cache_store.define_singleton_method(:increment) { |*, **| 11 }

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "Halo" } }
    end

    assert_redirected_to conversation_path
    assert_match(/Terlalu banyak pesan/, flash[:alert])
  ensure
    MessagesController.cache_store.singleton_class.remove_method(:increment)
  end

  # --- photo attachment ---
  test "a photo with text is saved and attached" do
    sign_in_as @buyer

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "Ini bukti transfernya", photo: uploaded_photo } }
    end

    message = Message.last
    assert message.photo.attached?
    assert_equal "Ini bukti transfernya", message.body
    assert_redirected_to conversation_path
  end

  test "a photo without any text is saved" do
    sign_in_as @buyer

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "", photo: uploaded_photo } }
    end

    assert Message.last.photo.attached?
    assert_equal "", Message.last.body
  end

  test "a photo sent through turbo_stream appears for the sender via the photo route only" do
    sign_in_as @buyer

    post conversation_messages_path, params: { message: { body: "", photo: uploaded_photo } }, as: :turbo_stream

    assert_response :success
    assert_turbo_stream action: "append", target: "messages"
    assert_includes response.body, message_photo_path(Message.last, ukuran: "kecil")
    assert_not_includes response.body, "rails/active_storage"
  end

  test "a photo sent with product_id keeps the product context" do
    sign_in_as @buyer

    post conversation_messages_path, params: { message: { body: "Warna ini ada?", photo: uploaded_photo }, product_id: @product.id }

    assert_equal @product, Message.last.context
  end

  test "a GIF is rejected with 422 and a reason, no message is created" do
    sign_in_as @buyer

    assert_no_difference "Message.count" do
      post conversation_messages_path,
           params: { message: { body: "ini gif", photo: uploaded_photo(content: "GIF89a" + ("x" * 30), type: "image/gif", name: "a.gif") } },
           as: :turbo_stream
    end

    assert_response :unprocessable_content
    assert_select "turbo-stream[action=update][target=chat-error]", text: /Foto harus berformat/
  end

  test "a photo over 5 MB is rejected with 422 and a reason" do
    sign_in_as @buyer

    assert_no_difference "Message.count" do
      post conversation_messages_path,
           params: { message: { body: "besar", photo: uploaded_photo(content: "a" * (5.megabytes + 1)) } },
           as: :turbo_stream
    end

    assert_response :unprocessable_content
    assert_select "turbo-stream[action=update][target=chat-error]", text: /Foto maksimal 5 MB/
  end
end
