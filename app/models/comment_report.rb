class CommentReport < ApplicationRecord
  MAX_NOTE = 300
  REASON_LABELS = {
    "spam" => "Spam",
    "abusive" => "Kasar atau menyinggung",
    "irrelevant" => "Tidak relevan",
    "other" => "Lainnya"
  }.freeze

  belongs_to :user
  belongs_to :comment
  after_create_commit :hide_comment_if_reported

  enum :reason, { spam: 0, abusive: 1, irrelevant: 2, other: 3 }, validate: { message: "tidak valid" }
  enum :status, { pending: 0, resolved: 1 }

  validates :note, length: { maximum: MAX_NOTE }
  # validations for creating a report on cre
  validate :must_not_be_reported_already, on: :create
  validate :must_not_be_own_comment, on: :create
  validate :comment_must_be_visible, on: :create

  private

  def must_not_be_reported_already
    return if user.nil? || comment.nil?
    errors.add(:base, "Anda sudah melaporkan komentar ini.") if CommentReport.exists?(user: user, comment: comment)
  end

  def must_not_be_own_comment
    return if user.nil? || comment.nil?
    errors.add(:base, "Anda tidak dapat melaporkan komentar sendiri.") if comment.user_id == user_id
  end

  def comment_must_be_visible
    return if comment.nil?
    errors.add(:base, "Komentar ini sudah disembunyikan.") if comment.hidden?
  end

  def hide_comment_if_reported
    comment.hide_if_reported!
  end
end
