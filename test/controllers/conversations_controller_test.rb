require "test_helper"

class ConversationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @pembeli = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @lain = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @produk = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
  end

  test "tamu diarahkan ke halaman login" do
    get conversation_path

    assert_redirected_to new_session_path
  end

  test "pembeli login melihat chat dan percakapannya terbentuk" do
    sign_in_as @pembeli

    assert_difference "Conversation.count", 1 do
      get conversation_path
    end

    assert_response :success
    assert_select "h1", text: /Chat dengan toko/
  end

  test "hanya pesan percakapan sendiri yang tampil" do
    Conversation.untuk(@pembeli).messages.create!(user: @pembeli, body: "pesan milik budi")
    Conversation.untuk(@lain).messages.create!(user: @lain, body: "rahasia pembeli lain")
    sign_in_as @pembeli

    get conversation_path

    assert_includes response.body, "pesan milik budi"
    assert_not_includes response.body, "rahasia pembeli lain"
  end

  test "isi pesan yang berisi script tampil sebagai teks" do
    Conversation.untuk(@pembeli).messages.create!(user: @pembeli, body: "<script>alert(1)</script>")
    sign_in_as @pembeli

    get conversation_path

    assert_select "#messages script", false
    assert_includes response.body, "&lt;script&gt;alert(1)&lt;/script&gt;"
  end

  test "product_id yang valid menampilkan konteks produk di form" do
    sign_in_as @pembeli

    get conversation_path(product_id: @produk.id)

    assert_select ".chat-konteks", text: /Tentang: Kemeja Biru/
    assert_select "input[type=hidden][name=product_id][value=?]", @produk.id.to_s
  end

  test "order_id milik pembeli menampilkan konteks pesanan dengan nomor invoice" do
    pesanan = buat_pesanan(user: @pembeli, produk: @produk)
    sign_in_as @pembeli

    get conversation_path(order_id: pesanan.id)

    assert_select ".chat-konteks", text: /Tentang: Pesanan #{Regexp.escape(pesanan.invoice_number)}/
    assert_select "input[type=hidden][name=order_id][value=?]", pesanan.id.to_s
  end

  test "order_id milik user lain diabaikan" do
    pesanan_lain = buat_pesanan(user: @lain, produk: @produk)
    sign_in_as @pembeli

    get conversation_path(order_id: pesanan_lain.id)

    assert_response :success
    assert_select ".chat-konteks", false
    assert_select "input[name=order_id]", false
  end

  test "konteks produk yang sudah dihapus tidak membuat halaman error" do
    produk_sementara = Product.create!(name: "Produk Sementara", price: 1000, stock: 1)
    Conversation.untuk(@pembeli).messages.create!(user: @pembeli, body: "Masih ada stok?", context: produk_sementara)
    produk_sementara.destroy!
    sign_in_as @pembeli

    get conversation_path

    assert_response :success
    assert_includes response.body, "Masih ada stok?"
    assert_includes response.body, "tidak tersedia"
  end

  # --- real-time ---
  test "halaman hanya berlangganan stream percakapan sendiri" do
    milik_sendiri = Conversation.untuk(@pembeli)
    milik_lain = Conversation.untuk(@lain)
    sign_in_as @pembeli

    get conversation_path

    assert_select "turbo-cable-stream-source[signed-stream-name=?]", Turbo::StreamsChannel.signed_stream_name(milik_sendiri)
    assert_select "turbo-cable-stream-source", 1
    assert_not_includes response.body, Turbo::StreamsChannel.signed_stream_name(milik_lain)
  end

  test "halaman terhubung ke controller Stimulus chat" do
    sign_in_as @pembeli

    get conversation_path(product_id: @produk.id)

    assert_select "[data-controller=chat] #messages[data-chat-target=daftar]"
    assert_select "[data-controller=chat] form[data-chat-target=form][data-action*=?]", "turbo:submit-end->chat#reset"
    assert_select "form #chat-error"
    assert_select "#chat-konteks.chat-konteks"
    assert_select "form #chat-konteks-field input[type=hidden][name=product_id]"
  end
end
