require "test_helper"

class ProductDiscussionsTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @responder = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @product = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
  end

  def post_comment(body, user: @user, parent: nil, status: :visible)
    Comment.create!(user: user, product: @product, body: body, parent: parent, status: status)
  end

  test "shows comments and their replies" do
    top_comment = post_comment("Ukurannya pas?")
    post_comment("Pas kok, sudah beli", user: @responder, parent: top_comment)
    get product_url(@product)
    assert_response :success
    assert_select "#discussion", /Diskusi \(2\)/
    assert_select "#discussion", /Ukurannya pas\?/
    assert_select "#discussion", /Pas kok, sudah beli/
  end

  test "hidden comment does not show its body but its replies remain visible" do
    top_comment = post_comment("isi rahasia", status: :hidden)
    post_comment("balasan masih ada", user: @responder, parent: top_comment)
    get product_url(@product)
    assert_not_includes response.body, "isi rahasia"
    assert_includes response.body, "disembunyikan oleh admin"
    assert_includes response.body, "balasan masih ada"
  end

  test "discussion count only counts visible comments" do
    post_comment("terlihat")
    post_comment("tersembunyi", status: :hidden)
    get product_url(@product)
    assert_select "#discussion", /Diskusi \(1\)/
  end

  test "HTML in the body is escaped" do
    post_comment("<script>alert(1)</script>")
    get product_url(@product)
    assert_includes response.body, "&lt;script&gt;"
    assert_not_includes response.body, "<script>alert(1)"
  end

  test "guest sees the login prompt and no form" do
    get product_url(@product)
    assert_select "form[action=?]", product_comments_path(@product), 0
    assert_select "#discussion a[href=?]", new_session_path
  end

  test "signed-in buyer sees the form" do
    sign_in_as @user
    get product_url(@product)
    assert_select "form[action=?]", product_comments_path(@product)
  end

  test "replies also have a reply button and its form addresses the author" do
    top_comment = post_comment("Ukurannya pas?")
    post_comment("Pas kok", user: @responder, parent: top_comment)
    sign_in_as @user
    get product_url(@product)
    assert_select "#discussion details", 3                # one on the top-level comment, one on the reply
    assert_select "#discussion details textarea", text: /@Sari/
  end

  test "top-level comments are paginated, newest first" do
  7.times { |i| post_comment("komentar ke-#{i + 1}") }
  get product_url(@product)
  assert_includes response.body, "komentar ke-7"
  assert_not_includes response.body, "komentar ke-2"
  assert_select "#discussion a[href*=?]", "reply_page=2"
  assert_select "#discussion a[href*=?]", "#discussion"
end

test "second page shows older comments" do
  7.times { |i| post_comment("komentar ke-#{i + 1}") }
  get product_url(@product, reply_page: 2)
  assert_includes response.body, "komentar ke-1"
  assert_includes response.body, "komentar ke-2"
  assert_not_includes response.body, "komentar ke-7"
end

test "replies are collapsed and show their count" do
  top_comment = post_comment("Tanya")
  post_comment("Jawab 1", user: @responder, parent: top_comment)
  post_comment("Jawab 2", user: @responder, parent: top_comment)
  get product_url(@product)
  assert_select "#discussion details > summary", /Lihat 2 balasan/
  assert_select "#discussion details[open]", 0
end

test "replies are expanded when ?open=id of the top-level comment is given" do
  top_comment = post_comment("Tanya")
  post_comment("Jawab", user: @responder, parent: top_comment)
  get product_url(@product, open: top_comment.id)
  assert_select "#discussion details[open] > summary", /Lihat 1 balasan/
end
end
