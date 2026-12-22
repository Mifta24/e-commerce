require "test_helper"

class Admin::MessagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @buyer = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
    @conversation = Conversation.for_user(@buyer)
  end

  test "admin replies in the targeted conversation" do
    sign_in_as @admin

    assert_difference "@conversation.messages.count", 1 do
      post admin_conversation_messages_path(@conversation), params: { message: { body: "Halo, bisa dibantu?" } }
    end

    message = @conversation.messages.last
    assert_equal @admin, message.user
    assert_equal "Halo, bisa dibantu?", message.body
    assert_redirected_to admin_conversation_path(@conversation)
    assert_nil flash[:alert]
  end

  test "an admin who sends too many replies is stopped (html redirects back with a warning)" do
    sign_in_as @admin
    Admin::MessagesController.cache_store.define_singleton_method(:increment) { |*, **| 999 }

    assert_no_difference "@conversation.messages.count" do
      post admin_conversation_messages_path(@conversation), params: { message: { body: "Halo" } }
    end

    assert_redirected_to admin_conversation_path(@conversation)
    assert_match(/Terlalu banyak/, flash[:alert])
  ensure
    Admin::MessagesController.cache_store.singleton_class.remove_method(:increment)
  end

  test "an admin who sends too many replies is stopped (turbo stream shows the error in the chat)" do
    sign_in_as @admin
    Admin::MessagesController.cache_store.define_singleton_method(:increment) { |*, **| 999 }

    assert_no_difference "@conversation.messages.count" do
      post admin_conversation_messages_path(@conversation), params: { message: { body: "Halo" } },
           headers: { "Accept" => "text/vnd.turbo-stream.html" }
    end

    assert_response :too_many_requests
    assert_match(/chat-error/, response.body)
  ensure
    Admin::MessagesController.cache_store.singleton_class.remove_method(:increment)
  end

  test "admin reply carries no context even when product_id is sent" do
    sign_in_as @admin

    post admin_conversation_messages_path(@conversation),
         params: { message: { body: "Halo" }, product_id: @product.id }

    assert_nil Message.last.context
  end

  test "blank reply is rejected with a reason" do
    sign_in_as @admin

    assert_no_difference "Message.count" do
      post admin_conversation_messages_path(@conversation), params: { message: { body: "  " } }
    end

    assert_redirected_to admin_conversation_path(@conversation)
    assert flash[:alert].present?
  end

  test "regular buyer cannot send through the admin route" do
    sign_in_as @buyer

    assert_no_difference "Message.count" do
      post admin_conversation_messages_path(@conversation), params: { message: { body: "menyusup" } }
    end

    assert_redirected_to root_path
  end

  test "guest is redirected to login" do
    assert_no_difference "Message.count" do
      post admin_conversation_messages_path(@conversation), params: { message: { body: "Halo" } }
    end

    assert_redirected_to new_session_path
  end

  # --- real-time: responses for Turbo ---
  test "reply via turbo_stream shows up on the admin screen immediately with the same id as the broadcast" do
    sign_in_as @admin

    post admin_conversation_messages_path(@conversation), params: { message: { body: "balasan sekali saja" } }, as: :turbo_stream

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_turbo_stream action: "append", target: "messages"
    assert_includes response.body, %(id="message_#{Message.last.id}")
    assert_equal 1, response.body.scan("balasan sekali saja").size
    assert_select "turbo-stream[action=update][target=chat-error]"
  end

  test "blank reply via turbo_stream is answered with 422 and the reason" do
    sign_in_as @admin

    post admin_conversation_messages_path(@conversation), params: { message: { body: "  " } }, as: :turbo_stream

    assert_response :unprocessable_content
    assert_select "turbo-stream[action=update][target=chat-error]", text: /Pesan atau foto harus diisi/
  end

  test "Redis down: the message is still saved and the sender gets no server error" do
    sign_in_as @admin
    ActionCable.server.define_singleton_method(:broadcast) { |*| raise Errno::ECONNREFUSED }

    assert_difference "Message.count", 1 do
      post admin_conversation_messages_path(@conversation), params: { message: { body: "Halo" } }, as: :turbo_stream
    end

    assert_response :success
  ensure
    ActionCable.server.singleton_class.remove_method(:broadcast)
  end

  # --- photo attachment ---
  test "admin replies with a photo" do
    sign_in_as @admin

    assert_difference "@conversation.messages.count", 1 do
      post admin_conversation_messages_path(@conversation), params: { message: { body: "Ini fotonya", photo: uploaded_photo } }
    end

    message = @conversation.messages.last
    assert_equal @admin, message.user
    assert message.photo.attached?
  end

  test "admin photo through turbo_stream is shown to the sender via the photo route only" do
    sign_in_as @admin

    post admin_conversation_messages_path(@conversation), params: { message: { body: "", photo: uploaded_photo } }, as: :turbo_stream

    assert_response :success
    assert_includes response.body, message_photo_path(@conversation.messages.last, size: "small")
    assert_not_includes response.body, "rails/active_storage"
  end

  test "admin GIF is rejected with 422" do
    sign_in_as @admin

    assert_no_difference "Message.count" do
      post admin_conversation_messages_path(@conversation),
           params: { message: { body: "gif", photo: uploaded_photo(content: "GIF89a" + ("x" * 30), type: "image/gif", name: "a.gif") } },
           as: :turbo_stream
    end

    assert_response :unprocessable_content
    assert_select "turbo-stream[action=update][target=chat-error]", text: /Foto harus berformat/
  end
end
