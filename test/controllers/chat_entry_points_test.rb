require "test_helper"

# Chat entry points: users do not need to type the /conversation URL themselves
class ChatEntryPointsTest < ActionDispatch::IntegrationTest
  setup do
    @buyer = User.create!(name: "Budi Pembeli", email_address: "budi@example.com", password: "password")
    @admin = User.create!(name: "Admin Toko", email_address: "admin@example.com", password: "password", role: :admin)
    @product = Product.create!(name: "Kemeja Biru", price: 100_000, stock: 5)
  end

  test "product page links to the chat with that product's context" do
    sign_in_as @buyer

    get product_path(@product)

    assert_select "a[href=?]", conversation_path(product_id: @product.id), text: /Tanya penjual/
  end

  test "guest also sees the ask-seller button, then is asked to log in when following it" do
    get product_path(@product)
    assert_select "a[href=?]", conversation_path(product_id: @product.id), text: /Tanya penjual/

    get conversation_path(product_id: @product.id)
    assert_redirected_to new_session_path
  end

  test "order page links to the chat with that order's context" do
    order = create_order(user: @buyer, product: @product)
    sign_in_as @buyer

    get order_path(order)

    assert_select "a[href=?]", conversation_path(order_id: order.id), text: /Tanya soal pesanan ini/
  end

  test "buyer's navbar chat icon leads to their chat" do
    sign_in_as @buyer

    get root_path

    assert_select "nav.site-nav a[title=Chat][aria-label=Chat][href=?]", conversation_path
    assert_select "nav.site-nav a[href=?]", admin_conversations_path, false
  end

  test "admin's navbar chat icon leads to the inbox" do
    sign_in_as @admin

    get root_path

    assert_select "nav.site-nav a[title=Chat][href=?]", admin_conversations_path
    assert_select "nav.site-nav a[href=?]", conversation_path, false
  end

  test "guest also sees the chat icon in the navbar" do
    get root_path

    assert_select "nav.site-nav a[title=Chat][href=?]", conversation_path
  end
end
