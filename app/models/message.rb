class Message < ApplicationRecord
  MAX_BODY = 1000
  # only two kinds of context may be attached to a message
  CONTEXT_TYPES = %w[Product Order].freeze

  belongs_to :conversation
  belongs_to :user # sender
  belongs_to :context, polymorphic: true, optional: true
  # photo format must be one of image/jpeg, image/png, or image/webp
  PHOTO_TYPES = %w[image/jpeg image/png image/webp].freeze
  MAX_PHOTO = 5.megabytes

  # normalize body: nil is allowed and is converted to an empty string
  normalizes :body, with: ->(text) { text.to_s.gsub("\r\n", "\n").strip }, apply_to_nil: true

  validates :body, length: { maximum: MAX_BODY, too_long: "maksimal %{count} karakter" }
  validate :body_or_photo_exist
  validate :photo_valid
  validate :valid_sender
  # context is only checked when the message is created: the product/order may be deleted later
  validate :valid_context, on: :create

  # image validation: presence, size, and content_type
  has_one_attached :photo do |attachable|
    attachable.variant :small, resize_to_limit: [ 320, 320 ]
  end

  # update last_message_at on the conversation so the conversation ordering stays correct
  after_create_commit :touch_conversation
  # for ActionCable: broadcast to the conversation channel so all participants receive new messages in real time
  after_create_commit :broadcast_to_conversation
  # for Turbo Streams: broadcast to the admin inbox so new messages appear in real time
  after_create_commit :broadcast_to_inbox

  # "admin" or "customer": used by CSS to decide which side the bubble goes on
  def role
    user.admin? ? "admin" : "customer"
  end

  # Finds the context from the id submitted by the form. Always looks up by id (not class
  # name) so user input never decides which class gets loaded. Orders are only looked up
  # among the buyer's own orders. Not found -> nil (the message is still sent).
  def self.find_context(user, product_id: nil, order_id: nil)
    if product_id.present?
      Product.find_by(id: product_id)
    elsif order_id.present?
      user.orders.find_by(id: order_id)
    end
  end

  scope :unread, -> { where(read_at: nil) }

  def self.unread_for(viewer)
    if viewer.admin?
      unread.joins(:user).merge(User.customer)
    else
      unread.joins(:conversation)
            .where(conversations: { user_id: viewer.id })
            .where.not(user_id: viewer.id)
    end
  end
  private

  def body_or_photo_exist
    if body.blank? && !photo.attached?
      errors.add(:base, "Pesan atau foto harus diisi")
    end
  end

  def photo_valid
    return unless photo.attached?

    if photo.byte_size > MAX_PHOTO
      errors.add(:photo, "maksimal 5 MB")                               # size
    elsif !PHOTO_TYPES.include?(photo.content_type)
      errors.add(:photo, "harus berformat JPG, PNG, atau WebP")         # type
    end
  end

  def valid_sender
    return if user.nil? || conversation.nil?

    unless user.admin? || user_id == conversation.user_id
      errors.add(:user, "bukan peserta percakapan ini")
    end
  end

  def valid_context
    return if context_type.blank?

    if CONTEXT_TYPES.exclude?(context_type) || context.nil?
      errors.add(:context, "tidak valid")
    elsif user&.admin?
      errors.add(:context, "tidak boleh ada pada pesan admin")
    elsif context_type == "Order" && context.user_id != conversation&.user_id
      errors.add(:context, "bukan pesanan pembeli ini")
    end
  end

  def touch_conversation
    conversation.update_column(:last_message_at, created_at)
  end

  def broadcast_to_conversation
    broadcast_append_to conversation
  rescue StandardError => e
    Rails.logger.error("Failed to broadcast message #{id}: #{e.message}")
  end

  def broadcast_to_inbox
    Turbo::StreamsChannel.broadcast_render_to(
      "admin_inbox",
      template: "admin/conversations/inbox_update",
      locals: {
        conversation: conversation,
        unread: conversation.unread_from_buyer_count,
        conversation_count: Conversation.with_messages.count
      }
    )
  rescue StandardError => e
    Rails.logger.error("Failed to broadcast message #{id} to inbox: #{e.message}")
  end
end
