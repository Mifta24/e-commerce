require "test_helper"

class Admin::MessagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @pembeli = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
    @percakapan = Conversation.untuk(@pembeli)
  end

  test "admin membalas di percakapan yang dituju" do
    sign_in_as @admin

    assert_difference "@percakapan.messages.count", 1 do
      post admin_conversation_messages_path(@percakapan), params: { message: { body: "Halo, bisa dibantu?" } }
    end

    pesan = @percakapan.messages.last
    assert_equal @admin, pesan.user
    assert_equal "Halo, bisa dibantu?", pesan.body
    assert_redirected_to admin_conversation_path(@percakapan)
    assert_nil flash[:alert]
  end

  test "balasan admin tidak membawa konteks meskipun product_id dikirim" do
    sign_in_as @admin

    post admin_conversation_messages_path(@percakapan),
         params: { message: { body: "Halo" }, product_id: @produk.id }

    assert_nil Message.last.context
  end

  test "balasan kosong ditolak dengan alasan" do
    sign_in_as @admin

    assert_no_difference "Message.count" do
      post admin_conversation_messages_path(@percakapan), params: { message: { body: "  " } }
    end

    assert_redirected_to admin_conversation_path(@percakapan)
    assert flash[:alert].present?
  end

  test "pembeli biasa tidak bisa mengirim lewat rute admin" do
    sign_in_as @pembeli

    assert_no_difference "Message.count" do
      post admin_conversation_messages_path(@percakapan), params: { message: { body: "menyusup" } }
    end

    assert_redirected_to root_path
  end

  test "tamu diarahkan ke login" do
    assert_no_difference "Message.count" do
      post admin_conversation_messages_path(@percakapan), params: { message: { body: "Halo" } }
    end

    assert_redirected_to new_session_path
  end

  # --- real-time: jawaban untuk Turbo ---
  test "balasan lewat turbo_stream langsung tampil di layar admin dengan id yang sama seperti siaran" do
    sign_in_as @admin

    post admin_conversation_messages_path(@percakapan), params: { message: { body: "balasan sekali saja" } }, as: :turbo_stream

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_turbo_stream action: "append", target: "messages"
    assert_includes response.body, %(id="message_#{Message.last.id}")
    assert_equal 1, response.body.scan("balasan sekali saja").size
    assert_select "turbo-stream[action=update][target=chat-error]"
  end

  test "balasan kosong lewat turbo_stream dijawab 422 beserta alasannya" do
    sign_in_as @admin

    post admin_conversation_messages_path(@percakapan), params: { message: { body: "  " } }, as: :turbo_stream

    assert_response :unprocessable_content
    assert_select "turbo-stream[action=update][target=chat-error]", text: /Pesan atau foto harus diisi/
  end

  test "Redis mati: pesan tetap tersimpan dan pengirim tidak mendapat error server" do
    sign_in_as @admin
    ActionCable.server.define_singleton_method(:broadcast) { |*| raise Errno::ECONNREFUSED }

    assert_difference "Message.count", 1 do
      post admin_conversation_messages_path(@percakapan), params: { message: { body: "Halo" } }, as: :turbo_stream
    end

    assert_response :success
  ensure
    ActionCable.server.singleton_class.remove_method(:broadcast)
  end
end
