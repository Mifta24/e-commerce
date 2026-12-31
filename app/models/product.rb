class Product < ApplicationRecord
  # The name must be present; price and stock must be numbers greater than or equal to 0.
  validates :name, presence: true
  validates :price,   numericality: { greater_than_or_equal_to: 0 }
  validates :stock,   numericality: { greater_than_or_equal_to: 0 }
  validate :image_must_be_valid

  has_many :cart_items, dependent: :destroy
  has_many :order_items, dependent: :restrict_with_error
  has_many :favorites, dependent: :destroy
  has_many :comments, dependent: :destroy
  has_many :ratings, dependent: :destroy
  # A product can belong to one category. If the category is deleted, the product is kept
  # and its category_id column is set to null.
  belongs_to :category, optional: true
  # image
  has_one_attached :image do |attachable|
    # image optimization: creates thumbnail and medium versions of the uploaded image, so the app can
    # show the size it needs, e.g. the thumbnail in product lists and the medium version on the product detail page.
    # The thumbnail is at most 300x300 pixels.
    attachable.variant :thumb, resize_to_limit: [ 300, 300 ], preprocessed: true, format: :webp
    # the medium version is at most 800x800 pixels.
    attachable.variant :medium, resize_to_limit: [ 800, 800 ], format: :webp
  end
  # Scopes make reusable queries: :low_stock returns products with stock between 1 and LOW_STOCK,
  # while :out_of_stock returns products with stock 0.
  # stock is considered low when it is this amount or less (but not yet out of stock)
  LOW_STOCK = 5
  scope :low_stock, -> { where(stock: 1..LOW_STOCK) }
  scope :out_of_stock, -> { where(stock: 0) }
  scope :for_card, -> { select(:id, :name, :price, :stock, :ratings_count, :ratings_stars_sum) }
  # --- audit (called by Admin::ProductsController, in the same transaction as the save) -------------
  # Only these fields are worth a log entry. Stock also moves by itself (checkout, cancel, return), and that
  # is NOT logged here: it already has an entry through the order. Only an admin's manual edit is.
  AUDITED_FIELDS = %w[name price stock].freeze

  # Call right after a successful save. A new record writes product.created, an existing one product.updated,
  # and an edit that changed none of AUDITED_FIELDS writes nothing.
  def audit_save!
    changes = saved_changes.slice(*AUDITED_FIELDS)
    return if changes.empty?

    if previously_new_record?
      # a brand new product has no "old" value: show the column default (price 0) as empty
      audit!("product.created", "changes" => changes.transform_values { |(_, new_value)| [ nil, new_value ] })
    else
      audit!("product.updated", "changes" => changes)
    end
  end

  # Call after a successful destroy. The name and last values are copied into the entry, because the product
  # itself is gone and the entry must still be readable.
  def audit_destroy!
    audit!("product.deleted", "changes" => AUDITED_FIELDS.index_with { |field| [ self[field], nil ] })
  end

  # Best-selling product of the last 30 days, based on the item quantity
  # in paid orders. If there are no sales yet, fall back to the newest product.
  def self.top_of_the_month
    # orders that count as a sale (Order::SOLD_STATUSES: paid, shipped, delivered, completed) created in the last 30 days.
    # Used to rank the best-selling product by the number of items ordered.
    sold_orders = Order.sold.within_days(30)
    # Arel.sql lets us embed a raw SQL fragment (the SUM ordering) in the ActiveRecord query
    # without Rails rejecting it as unsafe raw SQL.
    top_id = OrderItem
      .joins(:order) # join the orders table
      .merge(sold_orders) # merge the conditions from sold_orders
      .group(:product_id) # group results by product_id
      .order(Arel.sql("SUM(order_items.quantity) DESC")) # order by the number of items ordered, descending
      .pick(:product_id) # pick the product_id of the best seller

    # The home page renders this product's image and category name, so load both now
    # instead of letting the view run one extra query for each.
    shown = includes(:category).with_attached_image
    # no sale yet means top_id is nil: skip the lookup instead of running "WHERE id IS NULL"
    (shown.find_by(id: top_id) if top_id) ||
      shown.where.not(description: [ nil, "" ]).order(created_at: :desc).first ||
      shown.order(created_at: :desc).first
  end

  # "Highest Rated": weighted score, products without ratings last, then more ratings first
  scope :by_rating, -> { order(Arel.sql("rating_score DESC NULLS LAST"), ratings_count: :desc, id: :desc) }

  # average rounded to one decimal (same as shown on the card) is at least `stars`; unrated products excluded
  scope :min_rating, ->(stars) {
    where("ratings_count > 0 AND ROUND(ratings_stars_sum::numeric / ratings_count, 1) >= ?", stars)
  }

  def audit!(action, extra = {})
    AuditLog.record!(action, self, { "name" => name }.merge(extra))
  end

  def self.search(keyword)
    return all if keyword.blank?

    # pattern = "%#{keyword.downcase}%"
    # sanitize_sql_like builds a safe search pattern by escaping special characters that could affect the SQL query.
    pattern = "%#{sanitize_sql_like(keyword.strip)}%"
    where("name ILIKE :q OR description ILIKE :q", q: pattern)
  end

  # average stars to one decimal, read from the cached columns (no query); nil when there are no ratings yet
  def average_rating
    return nil if ratings_count.zero?

    (ratings_stars_sum.to_f / ratings_count).round(1)
  end

  def ratings_total = ratings_count

  # Recounts the cached rating numbers of one product from the ratings table.
  # Called by Rating after every change. A product that no longer exists matches no row, so nothing happens.
  def self.refresh_rating_cache(product_id)
    where(id: product_id).update_all(<<~SQL)
      ratings_count     = (SELECT COUNT(*) FROM ratings WHERE ratings.product_id = products.id),
      ratings_stars_sum = (SELECT COALESCE(SUM(stars), 0) FROM ratings WHERE ratings.product_id = products.id)
    SQL
  end

  private

  # Ensures the uploaded image is JPG, PNG, or WebP and no larger than 5 MB.
  # If the image is invalid, an error message is added to the product.
  def image_must_be_valid
    return unless image.attached?

    unless %w[image/jpeg image/png image/webp].include?(image.content_type)
      errors.add(:image, "harus berformat JPG, PNG, atau WebP")
    end

    if image.byte_size > 5.megabytes
      errors.add(:image, "maksimal 5 MB")
    end
  end
end
