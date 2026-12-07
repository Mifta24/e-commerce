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

  # --- real-time: jawaban untuk Turbo ---
  test "kirim lewat turbo_stream menampilkan gelembung ke pengirim dengan id yang sama seperti siaran" do
    sign_in_as @pembeli

    post conversation_messages_path, params: { message: { body: "tetap tampil walau koneksi putus" } }, as: :turbo_stream

    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_turbo_stream action: "append", target: "messages"
    # id yang sama membuat Turbo mengganti, bukan menggandakan, salinan dari siaran
    assert_includes response.body, %(id="message_#{Message.last.id}")
    assert_equal 1, response.body.scan("tetap tampil walau koneksi putus").size
    assert_select "turbo-stream[action=update][target=chat-error]"
  end

  test "kirim berhasil lewat turbo_stream melepas konteks dari form" do
    sign_in_as @pembeli

    post conversation_messages_path, params: { message: { body: "Ada ukuran L?" }, product_id: @produk.id }, as: :turbo_stream

    assert_equal @produk, Message.last.context
    assert_select "turbo-stream[action=remove][target=chat-konteks]"
    assert_select "turbo-stream[action=remove][target=chat-konteks-field]"
  end

  test "gagal lewat turbo_stream dijawab 422 beserta alasannya, konteks dipertahankan" do
    sign_in_as @pembeli

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "  " }, product_id: @produk.id }, as: :turbo_stream
    end

    assert_response :unprocessable_content
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_select "turbo-stream[action=update][target=chat-error]", text: /Pesan atau foto harus diisi/
    assert_select "turbo-stream[action=remove]", false
    assert_select "turbo-stream[action=append]", false
  end

  test "Redis mati: pesan tetap tersimpan dan pengirim tidak mendapat error server" do
    sign_in_as @pembeli
    ActionCable.server.define_singleton_method(:broadcast) { |*| raise Errno::ECONNREFUSED }

    assert_difference "Message.count", 1 do
      post conversation_messages_path, params: { message: { body: "Halo" } }, as: :turbo_stream
    end

    assert_response :success
  ensure
    ActionCable.server.singleton_class.remove_method(:broadcast)
  end

  test "kena batas kirim lewat turbo_stream dijawab 429 di kotak error, bukan pindah halaman" do
    sign_in_as @pembeli
    # cache test tidak menyimpan apa pun; tiru hitungan yang sudah melewati batas
    MessagesController.cache_store.define_singleton_method(:increment) { |*, **| 11 }

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "Halo" } }, as: :turbo_stream
    end

    assert_response :too_many_requests
    assert_select "turbo-stream[action=update][target=chat-error]", text: /Terlalu banyak pesan/
  ensure
    MessagesController.cache_store.singleton_class.remove_method(:increment)
  end

  test "kena batas kirim tanpa turbo tetap diarahkan dengan peringatan" do
    sign_in_as @pembeli
    MessagesController.cache_store.define_singleton_method(:increment) { |*, **| 11 }

    assert_no_difference "Message.count" do
      post conversation_messages_path, params: { message: { body: "Halo" } }
    end

    assert_redirected_to conversation_path
    assert_match(/Terlalu banyak pesan/, flash[:alert])
  ensure
    MessagesController.cache_store.singleton_class.remove_method(:increment)
  end
end
