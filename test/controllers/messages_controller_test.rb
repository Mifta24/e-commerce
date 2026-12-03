require "test_helper"

class MessagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @pembeli = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @lain = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @produk = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
  end

  test "tamu diarahkan ke login dan tidak ada pesan terbentuk" do
    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "Halo" } }
    end

    assert_redirected_to new_session_path
  end

  test "pesan dibuat atas nama pembeli di percakapannya sendiri" do
    sign_in_as @pembeli

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "Halo toko" } }
    end

    pesan = Message.last
    assert_equal "Halo toko", pesan.body
    assert_equal @pembeli, pesan.user
    assert_equal Conversation.find_by(user: @pembeli), pesan.conversation
    assert_redirected_to conversation_path
    assert_nil flash[:alert], "pengiriman yang berhasil tidak boleh membawa pesan error"
  end

  test "user_id dan conversation_id dari form diabaikan" do
    percakapan_lain = Conversation.untuk(@lain)
    sign_in_as @pembeli

    post conversation_messages_path,
         params: { message: { body: "Halo", user_id: @lain.id, conversation_id: percakapan_lain.id } }

    pesan = Message.last
    assert_equal @pembeli, pesan.user
    assert_equal Conversation.find_by(user: @pembeli), pesan.conversation
    assert_equal 0, percakapan_lain.messages.count
  end

  test "product_id yang valid menjadi konteks pesan" do
    sign_in_as @pembeli

    post conversation_messages_path, params: { message: { body: "Ada ukuran L?" }, product_id: @produk.id }

    assert_equal @produk, Message.last.context
  end

  test "order_id milik pembeli menjadi konteks pesan" do
    pesanan = buat_pesanan(user: @pembeli, produk: @produk)
    sign_in_as @pembeli

    post conversation_messages_path, params: { message: { body: "Kapan dikirim?" }, order_id: pesanan.id }

    assert_equal pesanan, Message.last.context
  end

  test "order_id milik user lain diabaikan, pesan tetap terkirim tanpa konteks" do
    pesanan_lain = buat_pesanan(user: @lain, produk: @produk)
    sign_in_as @pembeli

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "Halo" }, order_id: pesanan_lain.id }
    end

    assert_nil Message.last.context
  end

  test "product_id yang tidak ada diabaikan, pesan tetap terkirim tanpa konteks" do
    sign_in_as @pembeli

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "Halo" }, product_id: 0 }
    end

    assert_nil Message.last.context
  end

  test "pesan kosong atau hanya spasi tidak tersimpan" do
    sign_in_as @pembeli

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "   " } }
    end

    assert_redirected_to conversation_path
    assert flash[:alert].present?
  end

  test "pesan lebih dari 1000 karakter tidak tersimpan" do
    sign_in_as @pembeli

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "a" * 1001 } }
    end

    assert_redirected_to conversation_path
    assert flash[:alert].present?
  end

  test "tanpa parameter message dijawab 400, bukan error server" do
    sign_in_as @pembeli

    post conversation_messages_path

    assert_response :bad_request
  end
end
