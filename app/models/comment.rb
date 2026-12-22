class Comment < ApplicationRecord
  MAX_BODY = 1000
  # REPORT_THRESHOLD is the number of pending reports that hides a comment automatically
  REPORT_THRESHOLD = 3

  belongs_to :user
  belongs_to :product
  # optional: true because a top-level comment has no parent
  belongs_to :parent, class_name: "Comment", optional: true

  has_many :replies, -> { order(:created_at, :id) },
                      class_name: "Comment", foreign_key: "parent_id",
                      # inverse_of links replies with their parent so each side can reach the other.
                      inverse_of: :parent, dependent: :destroy
  has_many :reports, class_name: "CommentReport", dependent: :destroy

  enum :status, { visible: 0, hidden: 1 }

  validates :body, presence: true, length: { maximum: MAX_BODY }
  validate :parent_product_must_match

  # Returns only comments without a parent (parent_id: nil), i.e. top-level comments.
  scope :top_level, -> { where(parent_id: nil) }
  scope :reported, -> { where(id: CommentReport.pending.select(:comment_id)) }
  # count pending reports
  scope :with_pending_report_count, -> {
    joins(:reports).merge(CommentReport.pending)
      .group("comments.id")
      .select("comments.*", "COUNT(comment_reports.id) AS pending_reports_count")
      .order("pending_reports_count DESC, comments.id DESC")
  }

  def hide_if_reported!
    if reports.pending.count >= REPORT_THRESHOLD
      update!(status: :hidden)
    end
  end

  def resolve_reports!
    reports.pending.update_all(status: CommentReport.statuses[:resolved])
  end

  # Writes one audit entry about this comment. Public because the admin controller moderates it.
  # The comment text is deliberately NOT recorded: it stays in the comment itself, and a log must not copy it.
  def audit!(action, extra = {})
    AuditLog.record!(action, self, { "product_id" => product_id, "author_id" => user_id }.merge(extra))
  end

  private

  # The parent must be a top-level comment on the same product
  def parent_product_must_match
    return if parent.nil? # no validation needed when parent is nil

    errors.add(:parent, "harus komentar utama dari produk yang sama") if parent.product_id != product_id

    errors.add(:parent, "tidak boleh balasan ke balasan") if parent.parent_id.present?
  end
end
