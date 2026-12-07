require "test_helper"

class CommentTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(name: "Budi DOng", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", description: "Deskripsi Produk A", price: 10_000, stock: 3)
    @product2 = Product.create!(name: "Produk B", description: "Deskripsi Produk B", price: 20_000, stock: 3)
  end

  # builds a new comment; attributes can be overridden per test
  def newComment(**attributes)
    Comment.new({
      user: @user,
      product: @product,
      body: " pas ga???",
      status: 0
    }.merge(attributes))
  end

  test "valid with complete attributes" do
    assert newComment.valid?
  end

  test "body is required, including when it is only whitespace" do
    comment = newComment(body: "   ")
    assert_not comment.valid?
    assert_includes comment.errors[:body], "can't be blank"
  end

  test "body is at most 1000 characters" do
    comment = newComment(body: "a" * 1001)
    assert_not comment.valid?
    assert_includes comment.errors[:body], "is too long (maximum is 1000 characters)"
  end

  test "initial status is visible" do
    assert newComment.visible?
  end

  test "a reply must belong to the same product as its parent" do
    top_level = newComment.tap(&:save!) # build, save, then return the object
    reply = newComment(product: @product2, parent: top_level)
    # assert_not to make sure the reply is invalid because its product differs from its parent
    assert_not reply.valid?
    # assert reply.errors[:parent].any? to make sure the parent field has an error because the product differs from the parent
    assert reply.errors[:parent].any?
  end

  test "a reply to a reply is rejected" do
    top_level = newComment.tap(&:save!)
    reply = newComment(parent: top_level).tap(&:save!)
    # assert_not to make sure a reply to a reply is invalid
    assert_not newComment(parent: reply).valid?
  end

  test "the top_level scope only includes comments without a parent" do
    top_level = newComment.tap(&:save!)
    newComment(parent: top_level).save!
    # assert_equal to make sure only top-level comments are returned by the top_level scope
    assert_equal [ top_level ], Comment.top_level.to_a
  end

  test "deleting a parent deletes its replies" do
    top_level = newComment.tap(&:save!)
    newComment(parent: top_level).save!
    assert_difference "Comment.count", -2 do
      top_level.destroy
    end
  end

  test "deleting a product deletes its comments" do
    newComment.save!
    assert_difference "Comment.count", -1 do
      @product.destroy
    end
  end
end
