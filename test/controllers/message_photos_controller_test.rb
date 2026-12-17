require "test_helper"

# Chat photo server: only admins and the conversation owner may open photos
class MessagePhotosControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @budi = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @sari = User.create!(name: "Sari Pembeli", email_address: "sari@example.com", password: "password")
    @chat_budi = Conversation.for_user(@budi)
    @message = create_photo_message(conversation: @chat_budi, user: @budi, body: "Ini bukti transfernya")
  end

  test "conversation owner opens the original photo with safe headers" do
    sign_in_as @budi

    get message_photo_path(@message)

    assert_response :success
    assert_equal "image/png", response.media_type
    assert_equal SMALL_PNG.b, response.body.b
    assert response.headers["Content-Disposition"].start_with?("inline")
    assert_equal "nosniff", response.headers["X-Content-Type-Options"]
    assert_includes response.headers["Cache-Control"], "no-store"
  end

  test "small size is available to the owner" do
    sign_in_as @budi

    get message_photo_path(@message, size: "small")

    assert_response :success
    assert response.media_type.start_with?("image/")
    assert_not_empty response.body
  end

  test "admin may open any buyer's photo" do
    sign_in_as @admin

    get message_photo_path(@message)

    assert_response :success
    assert_equal SMALL_PNG.b, response.body.b
  end

  test "another buyer gets 404 and does not receive the file contents" do
    sign_in_as @sari

    get message_photo_path(@message)
    assert_response :not_found
    assert_not_includes response.body.b, SMALL_PNG.b

    get message_photo_path(@message, size: "small")
    assert_response :not_found
  end

  test "guest is redirected to login" do
    get message_photo_path(@message)

    assert_redirected_to new_session_path
  end

  test "message without a photo and nonexistent id are answered with 404, not 500" do
    text_message = @chat_budi.messages.create!(user: @budi, body: "hanya teks")
    sign_in_as @budi

    get message_photo_path(text_message)
    assert_response :not_found

    get message_photo_path(0)
    assert_response :not_found
  end

  test "corrupt file with an image type: small size falls back to the original file, not 500" do
    broken = @chat_budi.messages.create!(
      user: @budi, body: "",
      photo: { io: StringIO.new("bukan gambar"), filename: "rusak.png", content_type: "image/png", identify: false }
    )
    sign_in_as @budi

    get message_photo_path(broken, size: "small")

    assert_response :success
    assert_equal "bukan gambar", response.body
  end

  test "small size actually shrinks a large image, the original size is unchanged" do
    large_image = Vips::Image.black(800, 600).write_to_buffer(".png")
    large_message = create_photo_message(conversation: @chat_budi, user: @budi, content: large_image)
    sign_in_as @budi

    get message_photo_path(large_message, size: "small")
    small_image = Vips::Image.new_from_buffer(response.body, "")
    assert_operator small_image.width, :<=, 320
    assert_operator small_image.height, :<=, 320
    assert_in_delta 800.0 / 600, small_image.width.to_f / small_image.height, 0.05

    get message_photo_path(large_message)
    original = Vips::Image.new_from_buffer(response.body, "")
    assert_equal [ 800, 600 ], [ original.width, original.height ]
  end

  # connects the view to the controller: each side passing on its own is not enough
  test "the image shown in the chat bubble is the small variant" do
    large_image = Vips::Image.black(800, 600).write_to_buffer(".png")
    create_photo_message(conversation: @chat_budi, user: @budi, content: large_image)
    sign_in_as @budi

    # take the address from the page itself, just like the browser does
    get conversation_path
    src = css_select("img.bubble-photo").last["src"]

    get src
    shown = Vips::Image.new_from_buffer(response.body, "")
    assert_operator shown.width, :<=, 320
  end
end
