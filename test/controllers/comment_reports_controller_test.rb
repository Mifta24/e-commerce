require "test_helper"

class CommentReportsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @author   = User.create!(name: "Penulis", email_address: "penulis@example.com", password: "password")
    @reporter = User.create!(name: "Pelapor", email_address: "pelapor@example.com", password: "password")
    @product  = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    @comment  = Comment.create!(user: @author, product: @product, body: "komentar penulis")
  end

  # sends a report like the form under a comment does
  def post_report(comment = @comment, reason: "spam", note: nil)
    post comment_reports_url(comment), params: { comment_report: { reason: reason, note: note } }
  end

  test "guest is redirected to login and creates no report" do
    assert_no_difference "CommentReport.count" do
      post_report
    end
    assert_redirected_to new_session_url
  end

  test "signed-in buyer reports a comment" do
    sign_in_as @reporter
    assert_difference "CommentReport.count", 1 do
      post_report(note: "iklan judi")
    end
    assert_redirected_to product_url(@product, anchor: "discussion")
    assert_equal "Laporan terkirim. Terima kasih.", flash[:notice]
    report = CommentReport.last
    assert_equal @reporter, report.user
    assert_equal @comment, report.comment
    assert report.spam?
    assert report.pending?
    assert_equal "iklan judi", report.note
  end

  test "reporting a reply redirects with the parent opened" do
    reply = Comment.create!(user: @author, product: @product, body: "balasan", parent: @comment)
    sign_in_as @reporter
    assert_difference "CommentReport.count", 1 do
      post_report(reply)
    end
    assert_redirected_to product_url(@product, open: @comment.id, anchor: "discussion")
  end

  test "unknown reason creates no report and shows a message" do
    sign_in_as @reporter
    assert_no_difference "CommentReport.count" do
      post_report(reason: "foo")
    end
    assert_redirected_to product_url(@product, anchor: "discussion")
    assert_not_nil flash[:alert]
  end

  test "reporting twice creates one report" do
    sign_in_as @reporter
    assert_difference "CommentReport.count", 1 do
      post_report
      post_report
    end
    assert_includes flash[:alert], "sudah melaporkan"
  end

  test "cannot report own comment" do
    sign_in_as @author
    assert_no_difference "CommentReport.count" do
      post_report
    end
    assert_includes flash[:alert], "komentar sendiri"
  end

  test "cannot report a hidden comment" do
    @comment.hidden!
    sign_in_as @reporter
    assert_no_difference "CommentReport.count" do
      post_report
    end
    assert_includes flash[:alert], "sudah disembunyikan"
  end

  test "three different buyers reporting hide the comment" do
    3.times do |i|
      buyer = User.create!(name: "Pembeli #{i}", email_address: "pembeli#{i}@example.com", password: "password")
      sign_in_as buyer
      post_report
    end
    assert @comment.reload.hidden?
  end

  test "a muted user can still report" do
    @reporter.mute!
    sign_in_as @reporter
    assert_difference "CommentReport.count", 1 do
      post_report
    end
  end
end
