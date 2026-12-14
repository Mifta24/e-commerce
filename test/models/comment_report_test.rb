require "test_helper"

class CommentReportTest < ActiveSupport::TestCase
  setup do
    @author   = User.create!(name: "Penulis", email_address: "penulis@example.com", password: "password")
    @reporter = User.create!(name: "Pelapor", email_address: "pelapor@example.com", password: "password")
    @product  = Product.create!(name: "Produk A", description: "Deskripsi", price: 10_000, stock: 3)
    @comment  = Comment.create!(user: @author, product: @product, body: "komentar")
  end

  # builds a valid report; attributes can be overridden per test
  def new_report(**attributes)
    CommentReport.new({ user: @reporter, comment: @comment, reason: :spam }.merge(attributes))
  end

  test "valid with a reason" do
    report = new_report
    assert report.valid?
    assert report.pending?
  end

  test "reason is required" do
    report = new_report(reason: nil)
    assert_not report.valid?
    assert report.errors[:reason].any?
  end

  test "an unknown reason is a validation error, not an exception" do
    report = new_report(reason: "foo")
    assert_nothing_raised { report.valid? }
    assert_not report.valid?
    assert_includes report.errors[:reason], "tidak valid"
  end

  test "note is at most 300 characters" do
    assert_not new_report(note: "a" * 301).valid?
    assert new_report(note: "a" * 300).valid?
  end

  test "the same user cannot report the same comment twice" do
    new_report.save!
    duplicate = new_report
    assert_not duplicate.valid?
    assert_includes duplicate.errors[:base], "Anda sudah melaporkan komentar ini."
  end

  test "the author cannot report their own comment" do
    report = new_report(user: @author)
    assert_not report.valid?
    assert_includes report.errors[:base], "Anda tidak dapat melaporkan komentar sendiri."
  end

  test "a hidden comment cannot be reported" do
    @comment.hidden!
    report = new_report
    assert_not report.valid?
    assert_includes report.errors[:base], "Komentar ini sudah disembunyikan."
  end

  test "deleting a comment deletes its reports" do
    new_report.save!
    assert_difference "CommentReport.count", -1 do
      @comment.destroy
    end
  end
end
