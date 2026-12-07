require "test_helper"

class Admin::CommentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    @visible_comment = Comment.create!(user: @customer, product: @product, body: "komentar terlihat")
    @hidden_comment = Comment.create!(user: @customer, product: @product, body: "komentar kasar", status: :hidden)
  end

  test "guest is redirected to login" do
    get admin_comments_url
    assert_redirected_to new_session_url
  end

  test "regular customer is denied access to the index" do
    sign_in_as @customer
    get admin_comments_url
    assert_redirected_to root_url
  end

  test "admin sees the list including the body of hidden comments" do
    sign_in_as @admin
    get admin_comments_url
    assert_response :success
    assert_includes response.body, "komentar terlihat"
    assert_includes response.body, "komentar kasar"
  end

  test "status filter shows only matching comments" do
    sign_in_as @admin
    get admin_comments_url(status: "hidden")
    assert_includes response.body, "komentar kasar"
    assert_not_includes response.body, "komentar terlihat"
  end

  test "admin hides then shows again" do
    sign_in_as @admin
    patch hide_admin_comment_url(@visible_comment)
    assert @visible_comment.reload.hidden?
    patch restore_admin_comment_url(@visible_comment)
    assert @visible_comment.reload.visible?
  end

  test "regular customer cannot hide or restore" do
    sign_in_as @customer
    patch hide_admin_comment_url(@visible_comment)
    assert @visible_comment.reload.visible?
    patch restore_admin_comment_url(@hidden_comment)
    assert @hidden_comment.reload.hidden?
  end

  test "guest cannot hide" do
    patch hide_admin_comment_url(@visible_comment)
    assert_redirected_to new_session_url
    assert @visible_comment.reload.visible?
  end

  test "hiding a nonexistent comment gives 404" do
    sign_in_as @admin
    patch hide_admin_comment_url(id: 0)
    assert_response :not_found
  end
end
