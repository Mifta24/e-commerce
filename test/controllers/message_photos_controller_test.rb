require "test_helper"

# Penyaji foto chat: hanya admin dan pemilik percakapan yang boleh membuka
class MessagePhotosControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @budi = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @sari = User.create!(name: "Sari Pembeli", email_address: "sari@example.com", password: "password")
    @chat_budi = Conversation.untuk(@budi)
    @pesan = buat_pesan_foto(percakapan: @chat_budi, user: @budi, body: "Ini bukti transfernya")
  end

  test "pemilik percakapan membuka foto asli dengan header yang aman" do
    sign_in_as @budi

    get message_photo_path(@pesan)

    assert_response :success
    assert_equal "image/png", response.media_type
    assert_equal PNG_KECIL.b, response.body.b
    assert response.headers["Content-Disposition"].start_with?("inline")
    assert_equal "nosniff", response.headers["X-Content-Type-Options"]
    assert_includes response.headers["Cache-Control"], "private"
  end

  test "ukuran kecil tersedia untuk pemilik" do
    sign_in_as @budi

    get message_photo_path(@pesan, ukuran: "kecil")

    assert_response :success
    assert response.media_type.start_with?("image/")
    assert_not_empty response.body
  end

  test "admin boleh membuka foto pembeli mana pun" do
    sign_in_as @admin

    get message_photo_path(@pesan)

    assert_response :success
    assert_equal PNG_KECIL.b, response.body.b
  end

  test "pembeli lain mendapat 404 dan tidak menerima isi berkas" do
    sign_in_as @sari

    get message_photo_path(@pesan)
    assert_response :not_found
    assert_not_includes response.body.b, PNG_KECIL.b

    get message_photo_path(@pesan, ukuran: "kecil")
    assert_response :not_found
  end

  test "tamu diarahkan ke login" do
    get message_photo_path(@pesan)

    assert_redirected_to new_session_path
  end

  test "pesan tanpa foto dan id yang tidak ada dijawab 404, bukan 500" do
    teks = @chat_budi.messages.create!(user: @budi, body: "hanya teks")
    sign_in_as @budi

    get message_photo_path(teks)
    assert_response :not_found

    get message_photo_path(0)
    assert_response :not_found
  end

  test "berkas rusak bertipe gambar: ukuran kecil jatuh ke berkas asli, bukan 500" do
    rusak = @chat_budi.messages.create!(
      user: @budi, body: "",
      photo: { io: StringIO.new("bukan gambar"), filename: "rusak.png", content_type: "image/png", identify: false }
    )
    sign_in_as @budi

    get message_photo_path(rusak, ukuran: "kecil")

    assert_response :success
    assert_equal "bukan gambar", response.body
  end

  test "ukuran kecil benar-benar mengecilkan gambar besar, ukuran asli tidak diubah" do
    besar = Vips::Image.black(800, 600).write_to_buffer(".png")
    pesan_besar = buat_pesan_foto(percakapan: @chat_budi, user: @budi, isi: besar)
    sign_in_as @budi

    get message_photo_path(pesan_besar, ukuran: "kecil")
    kecil = Vips::Image.new_from_buffer(response.body, "")
    assert_operator kecil.width, :<=, 320
    assert_operator kecil.height, :<=, 320
    assert_in_delta 800.0 / 600, kecil.width.to_f / kecil.height, 0.05

    get message_photo_path(pesan_besar)
    asli = Vips::Image.new_from_buffer(response.body, "")
    assert_equal [ 800, 600 ], [ asli.width, asli.height ]
  end
end
