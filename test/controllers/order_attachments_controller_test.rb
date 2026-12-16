require "test_helper"

class OrderAttachmentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @buyer = User.create!(name: "Pembeli", email_address: "buyer@example.com", password: "password")
    @other = User.create!(name: "Pembeli lain", email_address: "other@example.com", password: "password")
    @admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @product = Product.create!(name: "Produk", price: 10_000, stock: 3)
    @order = create_order(user: @buyer, product: @product)
    @payment = @order.payments.create!(amount: @order.total, sender_name: "Pembeli", sender_bank: "BCA", proof: uploaded_photo)
    @return_request = create_return_request(@order)
    @photo = @return_request.photos.first
    @files = {
      order_payment_proof_path(@order, @payment) => PhotoTestHelper::SMALL_PNG,
      order_return_photo_path(@order, @return_request, @photo) => "x"
    }
  end

  test "the buyer and admin can view both files with no-store responses" do
    [ @buyer, @admin ].each do |user|
      sign_in_as user
      @files.each do |path, content|
        get path
        assert_response :success
        assert_equal "image/png", response.media_type
        assert_equal content.b, response.body.b
        assert_includes response.headers["Cache-Control"], "no-store"
      end
    end
  end

  test "another buyer cannot view either file" do
    sign_in_as @other

    @files.each_key do |path|
      get path
      assert_response :not_found
    end
  end

  test "a guest must sign in before viewing either file" do
    @files.each_key do |path|
      get path
      assert_redirected_to new_session_path
    end
  end

  test "attachments must belong to the order in the URL" do
    sign_in_as @buyer
    another_order = create_order(user: @buyer, product: @product)

    get order_payment_proof_path(another_order, @payment)
    assert_response :not_found

    get order_return_photo_path(another_order, @return_request, @photo)
    assert_response :not_found
  end

  test "generic Active Storage routes are disabled" do
    storage_routes = Rails.application.routes.routes.select do |route|
      route.defaults[:controller].to_s.start_with?("active_storage/")
    end

    assert_empty storage_routes
  end

  test "a catalog product image is available to guests" do
    @product.image.attach(uploaded_photo)

    get product_image_path(@product, @product.image_attachment, "thumb")

    assert_response :success
    assert_equal "image/webp", response.media_type
  end
end
