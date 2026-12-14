require "test_helper"

class Admin::CommentReportsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product  = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    @comment  = Comment.create!(user: @customer, product: @product, body: "komentar bermasalah")
  end

  # files a report on the comment from a brand-new user (each user can report a comment only once)
  def report(comment, reason: :spam, note: nil)
    @reporter_count = (@reporter_count || 0) + 1
    reporter = User.create!(name: "Pelapor #{@reporter_count}", email_address: "pelapor#{@reporter_count}@example.com", password: "password")
    CommentReport.create!(user: reporter, comment: comment, reason: reason, note: note)
  end

  test "guest is redirected to login" do
    get admin_comment_reports_url
    assert_redirected_to new_session_url
  end

  test "regular customer is denied access" do
    sign_in_as @customer
    get admin_comment_reports_url
    assert_redirected_to root_url
  end

  test "admin sees reported comments with report count and reasons" do
    report(@comment, reason: :spam)
    report(@comment, reason: :abusive)
    sign_in_as @admin
    get admin_comment_reports_url
    assert_response :success
    assert_includes response.body, "komentar bermasalah"
    assert_includes response.body, "Budi"
    assert_includes response.body, "2 laporan"
    assert_includes response.body, "Spam"
    assert_includes response.body, "Kasar atau menyinggung"
  end

  test "comments without pending reports are not listed" do
    Comment.create!(user: @customer, product: @product, body: "komentar bersih")
    report(@comment)
    sign_in_as @admin
    get admin_comment_reports_url
    assert_includes response.body, "komentar bermasalah"
    assert_not_includes response.body, "komentar bersih"
  end

  test "resolved reports are not listed" do
    report(@comment).resolved!
    sign_in_as @admin
    get admin_comment_reports_url
    assert_not_includes response.body, "komentar bermasalah"
  end

  test "the comment with more pending reports comes first" do
    popular = Comment.create!(user: @customer, product: @product, body: "paling banyak dilaporkan")
    report(@comment)
    2.times { report(popular) }
    sign_in_as @admin
    get admin_comment_reports_url
    assert response.body.index("paling banyak dilaporkan") < response.body.index("komentar bermasalah")
  end

  test "a comment hidden automatically stays in the queue until an admin acts" do
    3.times { report(@comment) }
    assert @comment.reload.hidden?
    sign_in_as @admin
    get admin_comment_reports_url
    assert_includes response.body, "komentar bermasalah"
    assert_includes response.body, "3 laporan"
  end

  test "a note with HTML is shown as text" do
    report(@comment, note: "<script>alert(1)</script>")
    sign_in_as @admin
    get admin_comment_reports_url
    assert_not_includes response.body, "<script>alert(1)</script>"
    assert_includes response.body, "&lt;script&gt;"
  end

  test "empty queue shows a message" do
    sign_in_as @admin
    get admin_comment_reports_url
    assert_response :success
    assert_includes response.body, "Tidak ada laporan."
  end

  test "sidebar shows the number of reported comments as a badge" do
    other = Comment.create!(user: @customer, product: @product, body: "komentar lain")
    report(@comment)
    report(@comment)
    report(other)
    sign_in_as @admin
    get admin_root_url
    # two comments are reported (not three reports)
    assert_select "nav a[href=?] .badge", admin_comment_reports_path, text: "2"
  end

  test "sidebar has no badge when nothing is reported" do
    sign_in_as @admin
    get admin_root_url
    assert_select "nav a[href=?]", admin_comment_reports_path, text: /Laporan/
    assert_select "nav a[href=?] .badge", admin_comment_reports_path, 0
  end
end
