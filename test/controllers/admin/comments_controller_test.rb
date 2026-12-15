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

  # ---- reports (Task 7) ----

  # files a report on the comment from a brand-new user (each user can report a comment only once)
  def report(comment, reason: :spam)
    @reporter_count = (@reporter_count || 0) + 1
    reporter = User.create!(name: "Pelapor #{@reporter_count}", email_address: "pelapor#{@reporter_count}@example.com", password: "password")
    CommentReport.create!(user: reporter, comment: comment, reason: reason)
  end

  test "hide resolves pending reports of the comment" do
    pending = report(@visible_comment)
    sign_in_as @admin
    patch hide_admin_comment_url(@visible_comment)
    assert @visible_comment.reload.hidden?
    assert pending.reload.resolved?
  end

  test "restore resolves pending reports too" do
    # a comment can only hold pending reports while hidden when the threshold hid it automatically
    reports = Array.new(Comment::REPORT_THRESHOLD) { report(@visible_comment) }
    assert @visible_comment.reload.hidden?
    sign_in_as @admin
    patch restore_admin_comment_url(@visible_comment)
    assert @visible_comment.reload.visible?
    assert reports.all? { |r| r.reload.resolved? }
  end

  test "a restored comment is not hidden again by one new report" do
    3.times { report(@visible_comment) }
    assert @visible_comment.reload.hidden?
    sign_in_as @admin
    patch restore_admin_comment_url(@visible_comment)
    # reload: the controller changed the row, our in-memory copy would still say "hidden"
    assert @visible_comment.reload.visible?
    report(@visible_comment)
    assert @visible_comment.reload.visible?
  end

  test "dismiss_reports resolves reports and keeps the comment visible" do
    pending = report(@visible_comment)
    sign_in_as @admin
    patch dismiss_reports_admin_comment_url(@visible_comment)
    assert @visible_comment.reload.visible?
    assert pending.reload.resolved?
    assert_equal "Laporan diabaikan.", flash[:notice]
  end

  test "mute_author mutes the author, hides the comment and resolves its reports" do
    pending = report(@visible_comment)
    sign_in_as @admin
    patch mute_author_admin_comment_url(@visible_comment)
    assert @customer.reload.muted?
    assert @visible_comment.reload.hidden?
    assert pending.reload.resolved?
    assert_equal "Penulis dibisukan.", flash[:notice]
  end

  test "mute_author refuses to mute an admin" do
    admin_comment = Comment.create!(user: @admin, product: @product, body: "komentar admin")
    pending = report(admin_comment)
    sign_in_as @admin
    patch mute_author_admin_comment_url(admin_comment)
    assert_not @admin.reload.muted?
    assert admin_comment.reload.visible?
    assert pending.reload.pending?
    assert_equal "Admin tidak dapat dibisukan.", flash[:alert]
  end

  test "guest and regular customer cannot dismiss reports or mute authors" do
    pending = report(@visible_comment)
    patch dismiss_reports_admin_comment_url(@visible_comment)
    assert_redirected_to new_session_url
    patch mute_author_admin_comment_url(@visible_comment)
    assert_redirected_to new_session_url

    sign_in_as @customer
    patch dismiss_reports_admin_comment_url(@visible_comment)
    patch mute_author_admin_comment_url(@visible_comment)
    assert pending.reload.pending?
    assert_not @customer.reload.muted?
  end

  test "the report queue shows the action buttons" do
    report(@visible_comment)
    sign_in_as @admin
    get admin_comment_reports_url
    assert_select "form[action=?]", dismiss_reports_admin_comment_path(@visible_comment)
    assert_select "form[action=?]", hide_admin_comment_path(@visible_comment)
    assert_select "form[action=?]", mute_author_admin_comment_path(@visible_comment)
  end
end
