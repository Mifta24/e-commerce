require "test_helper"

# Every moderation decision of an admin (hide / restore / dismiss reports / mute / unmute) leaves one audit entry,
# written in the same transaction as the decision. The content itself (comment or review text) is never copied into the log.
class Admin::ModerationAuditTest < ActionDispatch::IntegrationTest
  setup do
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @author   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product  = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    @comment  = Comment.create!(user: @author, product: @product, body: "komentar rahasia banget")
    create_order(user: @author, product: @product)
    @rating   = Rating.create!(user: @author, product: @product, stars: 2, body: "ulasan rahasia banget")
    sign_in_as @admin
  end

  def logs(action) = AuditLog.where(action: action)

  def fail_audit_writes
    original = AuditLog.method(:record!)
    AuditLog.define_singleton_method(:record!) { |*, **| raise ActiveRecord::RecordInvalid }
    yield
  ensure
    AuditLog.define_singleton_method(:record!, original)
  end

  # ---- comments ----

  test "hiding a comment is audited" do
    assert_difference -> { logs("comment.hidden").count }, 1 do
      patch hide_admin_comment_url(@comment)
    end

    log = logs("comment.hidden").sole
    assert_equal @comment, log.auditable
    assert_equal @admin, log.actor
    assert_equal @product.id, log.details["product_id"]
    assert_equal @author.id, log.details["author_id"]
    assert_not_includes log.details.to_s, "rahasia"
  end

  test "restoring a comment is audited" do
    @comment.hidden!

    assert_difference -> { logs("comment.restored").count }, 1 do
      patch restore_admin_comment_url(@comment)
    end

    log = logs("comment.restored").sole
    assert_equal @comment, log.auditable
    assert_equal @admin, log.actor
  end

  test "dismissing reports is audited with how many were closed" do
    2.times do |i|
      reporter = User.create!(name: "Pelapor #{i}", email_address: "pelapor#{i}@example.com", password: "password")
      CommentReport.create!(user: reporter, comment: @comment, reason: :spam)
    end

    assert_difference -> { logs("comment.reports_dismissed").count }, 1 do
      patch dismiss_reports_admin_comment_url(@comment)
    end

    log = logs("comment.reports_dismissed").sole
    assert_equal @comment, log.auditable
    assert_equal @admin, log.actor
    assert_equal 2, log.details["reports"]
  end

  test "muting an author is audited on the author, and the hidden comment is audited too" do
    assert_difference({ -> { logs("user.muted").count } => 1, -> { logs("comment.hidden").count } => 1 }) do
      patch mute_author_admin_comment_url(@comment)
    end

    muted = logs("user.muted").sole
    assert_equal @author, muted.auditable
    assert_equal @admin, muted.actor
    assert_equal @comment.id, muted.details["comment_id"]
    assert_equal @comment, logs("comment.hidden").sole.auditable
  end

  test "an admin cannot be muted, and nothing is logged" do
    boss_comment = Comment.create!(user: @admin, product: @product, body: "komentar admin")

    assert_no_difference -> { AuditLog.count } do
      patch mute_author_admin_comment_url(boss_comment)
    end
    assert_not @admin.reload.muted?
  end

  test "a comment stays visible when its audit entry cannot be written" do
    fail_audit_writes { patch hide_admin_comment_url(@comment) }

    assert_response :unprocessable_content
    assert @comment.reload.visible?
  end

  test "an author is not muted when the audit entry cannot be written" do
    fail_audit_writes { patch mute_author_admin_comment_url(@comment) }

    assert_response :unprocessable_content
    assert_not @author.reload.muted?
    assert @comment.reload.visible?
  end

  # ---- reviews ----

  test "hiding a review is audited" do
    assert_difference -> { logs("rating.hidden").count }, 1 do
      patch hide_admin_rating_url(@rating)
    end

    log = logs("rating.hidden").sole
    assert_equal @rating, log.auditable
    assert_equal @admin, log.actor
    assert_equal @product.id, log.details["product_id"]
    assert_equal @author.id, log.details["author_id"]
    assert_not_includes log.details.to_s, "rahasia"
  end

  test "restoring a review is audited" do
    @rating.hidden!

    assert_difference -> { logs("rating.restored").count }, 1 do
      patch restore_admin_rating_url(@rating)
    end

    assert_equal @rating, logs("rating.restored").sole.auditable
  end

  test "a review stays visible when its audit entry cannot be written" do
    fail_audit_writes { patch hide_admin_rating_url(@rating) }

    assert_response :unprocessable_content
    assert @rating.reload.visible?
  end

  # ---- unmute ----

  test "unmuting a customer is audited" do
    @author.mute!

    assert_difference -> { logs("user.unmuted").count }, 1 do
      patch unmute_admin_customer_url(@author)
    end

    log = logs("user.unmuted").sole
    assert_equal @author, log.auditable
    assert_equal @admin, log.actor
  end

  test "a customer stays muted when the unmute audit entry cannot be written" do
    @author.mute!

    fail_audit_writes { patch unmute_admin_customer_url(@author) }

    assert_response :unprocessable_content
    assert @author.reload.muted?
  end

  # ---- who may do it ----

  test "a regular customer cannot moderate, so nothing is logged" do
    sign_out
    sign_in_as @author

    assert_no_difference -> { AuditLog.count } do
      patch hide_admin_comment_url(@comment)
      patch hide_admin_rating_url(@rating)
      patch unmute_admin_customer_url(@author)
    end
  end
end
