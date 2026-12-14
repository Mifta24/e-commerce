require "test_helper"

class CommentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    @other_product = Product.create!(name: "Kemeja", price: 50_000, stock: 3)
  end

  # posts a comment to @product, like the form on the product page
  def post_comment(body: "Ukurannya pas?", parent_id: nil)
    # sends a POST request to the product comments URL
    post product_comments_url(@product), params: { comment: { body: body, parent_id: parent_id } }
  end

  test "guest is redirected to login and creates no comment" do
    # assert_no_difference makes sure the comment count in the database does not change when post_comment is called
    assert_no_difference "Comment.count" do
      post_comment
    end
    assert_redirected_to new_session_url
  end

  test "signed-in buyer creates a top-level comment" do
    sign_in_as @user
    assert_difference "Comment.count", 1 do
      post_comment
    end
    assert_redirected_to product_url(@product, anchor: "discussion")
    assert_equal @user, Comment.last.user
  end

  test "blank body creates no comment and shows a message" do
    sign_in_as @user
    assert_no_difference "Comment.count" do
      post_comment(body: "   ")
    end
    assert_redirected_to product_url(@product, anchor: "discussion")
    assert_not_nil flash[:alert]
  end

  test "reply to a reply is attached to the top-level comment" do
    sign_in_as @user
    top_comment = Comment.create!(user: @user, product: @product, body: "Tanya")
    reply = Comment.create!(user: @user, product: @product, body: "Jawab", parent: top_comment)
    assert_difference "Comment.count", 1 do
      post_comment(body: "Terima kasih", parent_id: reply.id)
    end
    # make sure the newly created comment has the same parent_id as the top-level comment, not the reply
    assert_equal top_comment, Comment.order(:id).last.parent
  end

  test "invalid parent_id is rejected" do
    sign_in_as @user
    other_comment = Comment.create!(user: @user, product: @other_product, body: "Tanya")
    # a comment id from another product, a nonexistent id, and non-numeric text
    [ other_comment.id, 0, "abc" ].each do |id|
      assert_no_difference "Comment.count" do
        post_comment(parent_id: id)
      end
      assert_not_nil flash[:alert]
    end
  end

  test "muted user cannot create a comment" do
    @user.mute!
    sign_in_as @user
    assert_no_difference "Comment.count" do
      post_comment
    end
    assert_redirected_to product_url(@product, anchor: "discussion")
    assert_equal "Akun Anda dibatasi dan tidak dapat berkomentar.", flash[:alert]
  end

  test "muted user cannot reply either" do
    top_comment = Comment.create!(user: @user, product: @product, body: "Tanya")
    @user.mute!
    sign_in_as @user
    assert_no_difference "Comment.count" do
      post_comment(body: "Balasan", parent_id: top_comment.id)
    end
    assert_equal "Akun Anda dibatasi dan tidak dapat berkomentar.", flash[:alert]
  end

  test "a user who was unmuted can comment again" do
    @user.mute!
    @user.unmute!
    sign_in_as @user
    assert_difference "Comment.count", 1 do
      post_comment
    end
  end
end
