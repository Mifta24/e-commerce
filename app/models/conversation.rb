# One conversation per buyer with the store. All admins share the same conversation.
class Conversation < ApplicationRecord
  # number of latest messages shown on the chat page
  RECENT_LIMIT = 50

  belongs_to :user
  has_many :messages, dependent: :destroy

  # second layer after the unique database index: a clean error message instead of an exception
  validates :user_id, uniqueness: true

  scope :with_messages, -> { where.not(last_message_at: nil) }

  # conversations are created lazily: only when the buyer first needs one
  def self.for_user(user)
    find_or_create_by!(user: user)
  end

  # The latest 50 messages, ordered oldest to newest (reading order on screen).
  # Fetched newest first (desc + limit), then reversed. id breaks ties when timestamps are equal.
  def recent_messages
    messages.includes(:user, :context).with_attached_photo.order(created_at: :desc, id: :desc).limit(RECENT_LIMIT).reverse
  end

  # Mark all unread messages in this conversation as read by the given viewer.
  def mark_read_by(viewer)
    messages.unread_for(viewer).update_all(read_at: Time.current)
  end

  def unread_from_buyer_count
    messages.unread.joins(:user).merge(User.customer).count
  end
end
