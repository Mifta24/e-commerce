class User < ApplicationRecord
  has_secure_password
  has_many :sessions, dependent: :destroy
  has_many :addresses, dependent: :destroy
  has_one :cart, dependent: :destroy
  has_many :orders, dependent: :restrict_with_error
  has_many :favorites, dependent: :destroy
  has_many :comments, dependent: :destroy
  has_many :ratings, dependent: :destroy
  # chat with the store: one conversation per buyer, and the messages they send (admins send messages too)
  has_one :conversation, dependent: :destroy
  has_many :messages, dependent: :destroy
  # many-to-many relation between User and Product through the Favorite model, so a user's favorite products are available via user.favorite_products
  has_many :favorite_products, through: :favorites, source: :product
  has_many :return_requests, dependent: :restrict_with_error
  has_many :notifications, dependent: :destroy
  has_many :push_subscriptions, dependent: :destroy
  has_many :notification_preferences, dependent: :destroy
  has_many :comment_reports, dependent: :destroy

  validates :email_address, presence: true, uniqueness: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :name, presence: true
  # Ensures the password is at least 6 characters, only when creating a new user or changing the password.
  # If no password is given, this validation is skipped.
  validates :password, length: { minimum: 6 }, if: -> { new_record? || !password.nil? }, allow_nil: true

  normalizes :email_address, with: ->(e) { e.strip.downcase }

  enum :role, { customer: 0, admin: 1 }

  sold_statuses = Order.statuses.values_at(*Order::SOLD_STATUSES).join(",")
  active_refund_statuses = Refund.statuses.values_at(*Order::ACTIVE_REFUND_STATUSES).join(",")
  # true if the user has a completed order with this product. A returned order does not count
  # (owner's decision 2026-12-11): a buyer who sent the product back cannot rate it.
  def purchased?(product)
    orders.completed.joins(:order_items).exists?(order_items: { product_id: product.id })
  end

  # search by customer name or email
  def self.search(keyword)
    return all if keyword.blank?
    # sanitize_sql_like builds a safe search pattern by escaping special characters that could affect the SQL query,
    # such as the % wildcard used in LIKE queries. This ensures user input cannot cause security problems or SQL syntax errors.
    pattern = "%#{sanitize_sql_like(keyword.strip)}%"
    where("users.name ILIKE :q OR users.email_address ILIKE :q", q: pattern)
  end

  # Adds virtual columns: order_count (order count), total_spent (paid orders only),
  # and last_order_at (last order time). left_joins so users without orders still appear.
  scope :with_stats, -> {
    sold_statuses = Order.statuses.values_at(*Order::SOLD_STATUSES).join(",")
    left_joins(:orders)
      .group("users.id")
      .select("users.*",
        "COUNT (orders.id) AS order_count",
        "COALESCE(SUM(orders.total) FILTER (WHERE orders.status IN (#{sold_statuses}) AND NOT EXISTS (SELECT 1 FROM refunds WHERE refunds.order_id = orders.id AND refunds.status IN (#{active_refund_statuses}))), 0) AS total_spent",
        "MAX(orders.created_at) AS last_order_at"
      )
  }

  def change_password(attributes, action:)
    transaction do
      next false unless update(attributes)
      audit!(action, {}, actor: self)
      true
    end
  end

  def push_enabled_for?(kind)
    return false unless NotificationPreference::KINDS.include?(kind.to_s)

    pref = notification_preferences.find_by(kind: kind.to_s)
    pref ? pref.push_enabled : true
  end

  def muted?
    muted_at.present?
  end

  def mute!
    update!(muted_at: Time.current)
  end

  def unmute!
    update!(muted_at: nil)
  end

  # Writes one audit entry about this user. Public because the admin controller mutes and unmutes customers.
  # Nothing about the user is copied into the log: the entry points to the user, and `extra` adds the context.
  def audit!(action, extra = {}, actor: Current.user)
    AuditLog.record!(action, self, extra, actor: actor)
  end
end
