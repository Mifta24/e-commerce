require "test_helper"
require "turbo/broadcastable/test_helper"

class MessageTest < ActiveSupport::TestCase
  include Turbo::Broadcastable::TestHelper

  setup do
    @buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other_user = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @product = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
    @conversation = Conversation.for_user(@buyer)
  end

  def build_message(body: "Halo", user: @buyer, context: nil, photo: nil)
    @conversation.messages.new(body: body, user: user, context: context).tap do |message|
      message.photo.attach(**photo) if photo
    end
  end

  # arguments for photo.attach; identify: false = trust the type we state (to test rejection)
  def photo_file(content: SMALL_PNG, type: "image/png", name: "a.png", identify: true)
    { io: StringIO.new(content), filename: name, content_type: type, identify: identify }
  end

  test "valid from the buyer who owns the conversation" do
    assert build_message.valid?
  end

  test "valid from an admin" do
    assert build_message(user: @admin).valid?
  end

  test "rejected from another buyer" do
    assert_not build_message(user: @other_user).valid?
  end

  test "rejected when blank or only whitespace" do
    assert_not build_message(body: "").valid?
    assert_not build_message(body: "   ").valid?
  end

  test "length limit of 1000 characters" do
    assert build_message(body: "a" * 1000).valid?
    assert_not build_message(body: "a" * 1001).valid?
  end

  test "body is stripped of surrounding whitespace" do
    assert_equal "halo", build_message(body: "  halo  ").body
  end

  test "a product context is valid" do
    assert build_message(context: @product).valid?
  end

  test "an order context owned by the buyer is valid" do
    order = create_order(user: @buyer, product: @product)
    assert build_message(context: order).valid?
  end

  test "an order context owned by another user is rejected" do
    order = create_order(user: @other_user, product: @product)
    assert_not build_message(context: order).valid?
  end

  test "a context other than Product or Order is rejected" do
    assert_not build_message(context: @other_user).valid?
  end

  test "an admin message may not carry a context" do
    assert_not build_message(user: @admin, context: @product).valid?
  end

  test "role returns admin or customer" do
    assert_equal "admin", build_message(user: @admin).role
    assert_equal "customer", build_message.role
  end

  test "find_context finds a product" do
    assert_equal @product, Message.find_context(@buyer, product_id: @product.id)
  end

  test "find_context finds an order owned by the buyer" do
    order = create_order(user: @buyer, product: @product)
    assert_equal order, Message.find_context(@buyer, order_id: order.id)
  end

  test "find_context ignores an order owned by another user" do
    order = create_order(user: @other_user, product: @product)
    assert_nil Message.find_context(@buyer, order_id: order.id)
  end

  test "find_context is nil when the id does not exist or is not given" do
    assert_nil Message.find_context(@buyer, product_id: 0)
    assert_nil Message.find_context(@buyer, order_id: 0)
    assert_nil Message.find_context(@buyer)
  end

  test "find_context prefers product_id" do
    order = create_order(user: @buyer, product: @product)
    assert_equal @product, Message.find_context(@buyer, product_id: @product.id, order_id: order.id)
  end

  test "creating a message updates the conversation last_message_at" do
    message = build_message
    message.save!

    assert_equal message.reload.created_at, @conversation.reload.last_message_at
  end

  # --- real-time ---
  test "a new message is broadcast once to its conversation stream" do
    assert_turbo_stream_broadcasts @conversation, count: 1 do
      build_message.save!
    end
  end

  test "the broadcast appends a bubble to the messages list" do
    broadcasts = capture_turbo_stream_broadcasts(@conversation) { build_message(body: "Halo siaran").save! }

    assert_equal "append", broadcasts.first["action"]
    assert_equal "messages", broadcasts.first["target"]
    assert_includes broadcasts.first.to_html, "Halo siaran"
  end

  test "a message in another conversation is not broadcast to this conversation" do
    other_conversation = Conversation.for_user(@other_user)

    assert_no_turbo_stream_broadcasts @conversation do
      other_conversation.messages.create!(user: @other_user, body: "secret")
    end
  end

  test "a message that fails to save is not broadcast" do
    assert_no_turbo_stream_broadcasts @conversation do
      build_message(body: "   ").save
    end
  end

  test "script content inside the broadcast stays as text" do
    broadcasts = capture_turbo_stream_broadcasts(@conversation) { build_message(body: "<script>alert(1)</script>").save! }
    html = broadcasts.first.to_html

    assert_includes html, "&lt;script&gt;"
    assert_not_includes html, "<script>"
  end

  test "a failed broadcast does not fail saving the message" do
    # simulate Redis being down: every broadcast raises a connection error
    ActionCable.server.define_singleton_method(:broadcast) { |*| raise Errno::ECONNREFUSED }
    message = build_message

    assert_nothing_raised { message.save! }
    assert message.persisted?
    assert_not_nil @conversation.reload.last_message_at
  ensure
    ActionCable.server.singleton_class.remove_method(:broadcast)
  end

  test "rejection reasons are in Indonesian" do
    blank_message = build_message(body: "  ")
    too_long_message = build_message(body: "a" * 1001)
    blank_message.valid?
    too_long_message.valid?

    assert_includes blank_message.errors.full_messages, "Pesan atau foto harus diisi"
    assert_includes too_long_message.errors.full_messages, "Pesan maksimal 1000 karakter"
  end

  test "newlines from the browser (CRLF) count as one character" do
    # a textarea counts a newline as 1, but the browser sends it as \r\n
    message = build_message(body: ("a" * 495) + ("\r\n" * 10) + ("b" * 495))

    assert message.save, message.errors.full_messages.to_sentence
    assert_not_includes message.body, "\r"
  end

  # --- photo attachment ---
  test "valid with a photo only and no text" do
    message = build_message(body: "", photo: photo_file)

    assert message.valid?, message.errors.full_messages.to_sentence
    message.save!
    assert message.reload.photo.attached?
    assert_equal "", message.body
  end

  test "valid with a photo and text" do
    assert build_message(body: "Ini bukti transfernya", photo: photo_file).valid?
  end

  test "nil text with a photo is stored as an empty string" do
    message = build_message(body: nil, photo: photo_file)

    message.save!
    assert_equal "", message.reload.body
  end

  test "no text and no photo is rejected with a clear reason" do
    message = build_message(body: "   ")

    assert_not message.valid?
    assert_includes message.errors.full_messages, "Pesan atau foto harus diisi"
  end

  test "text over 1000 characters is still rejected even with a photo" do
    message = build_message(body: "a" * 1001, photo: photo_file)

    assert_not message.valid?
    assert_includes message.errors.full_messages, "Pesan maksimal 1000 karakter"
  end

  test "GIF and SVG are rejected" do
    {
      "image/gif" => "g.gif",
      "image/svg+xml" => "s.svg",
      "application/pdf" => "d.pdf"
    }.each do |type, name|
      message = build_message(photo: photo_file(type: type, name: name, identify: false))

      assert_not message.valid?, "#{type} should be rejected"
      assert_includes message.errors.full_messages, "Foto harus berformat JPG, PNG, atau WebP"
    end
  end

  test "JPG and WebP are accepted" do
    assert build_message(photo: photo_file(type: "image/jpeg", name: "a.jpg", identify: false)).valid?
    assert build_message(photo: photo_file(type: "image/webp", name: "a.webp", identify: false)).valid?
  end

  test "a photo over 5 MB is rejected, exactly 5 MB is accepted" do
    large = build_message(photo: photo_file(content: "a" * (5.megabytes + 1), identify: false))
    exact = build_message(photo: photo_file(content: "a" * 5.megabytes, identify: false))

    assert_not large.valid?
    assert_includes large.errors.full_messages, "Foto maksimal 5 MB"
    assert exact.valid?, exact.errors.full_messages.to_sentence
  end

  test "the photo has a small variant that can be generated" do
    message = build_message(body: "", photo: photo_file)
    message.save!

    assert_not_empty message.photo.variant(:small).processed.download
  end

  test "the broadcast of a photo message uses the photo route, never Active Storage addresses" do
    message = nil
    broadcasts = capture_turbo_stream_broadcasts(@conversation) do
      message = @conversation.messages.create!(user: @buyer, body: "", photo: photo_file)
    end
    html = broadcasts.first.to_html

    assert_includes html, Rails.application.routes.url_helpers.message_photo_path(message, ukuran: "kecil")
    assert_not_includes html, "rails/active_storage"
  end
end
