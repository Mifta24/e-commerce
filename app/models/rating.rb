class Rating < ApplicationRecord
  MAX_BODY = 1000

  belongs_to :user
  belongs_to :product


  enum :status, { visible: 0, hidden: 1 }
  MAX_PHOTOS = 3

  has_many_attached :photos do |attachable|
    attachable.variant :thumb, resize_to_limit: [ 160, 160 ], preprocessed: true, format: :webp
    attachable.variant :medium, resize_to_limit: [ 800, 800 ], format: :webp
  end
  normalizes :body, with: ->(text) { text.strip.presence }

  # numericality reads the raw form value, so "4.5" and "abc" are rejected
  validates :stars, numericality: { only_integer: true, in: 1..5 }
  validates :user_id, uniqueness: { scope: :product_id, message: "hanya boleh memberi rating satu kali untuk setiap produk" }
  validates :body, length: { maximum: MAX_BODY }
  validate :must_have_purchased
  validate :photos_must_be_valid

  scope :with_review, -> { where.not(body: nil).or(where(id: ActiveStorage::Attachment.where(record_type: "Rating", name: "photos").select(:record_id))) }

  # Writes one audit entry about this review. Public because the admin controller moderates it.
  # The review text and photos are deliberately NOT recorded: they stay in the review itself.
  def audit!(action, extra = {})
    AuditLog.record!(action, self, { "product_id" => product_id, "author_id" => user_id }.merge(extra))
  end

  # after the rating is really saved (or deleted), recount the product's cached numbers
  after_commit :refresh_product_rating_cache

  private
  # validates the attached photos: maximum number is MAX_PHOTOS, each photo must be JPG, PNG, or WebP, and each photo must be no larger than 5 MB.
  def photos_must_be_valid
    attached_photos = photos.attachments
    errors.add(:photos, "maksimal #{MAX_PHOTOS} foto") if attached_photos.size > MAX_PHOTOS
    attached_photos.each do |photo|
      errors.add(:photos, "harus berformat JPG, PNG, atau WebP") unless %w[image/jpeg image/png image/webp].include?(photo.content_type)
      errors.add(:photos, "maksimal 5 MB per foto") if photo.byte_size > 5.megabytes
    end
  end


  def must_have_purchased
    return if user.nil? || product.nil? # if user or product is nil, skip the validation

    # unless runs the block when the condition is not met. Here, if the user has not
    # purchased the product, an error message is added to the rating.
    unless user.purchased?(product)
      errors.add(:base, "Hanya pelanggan yang sudah membeli produk ini yang boleh memberi rating")
    end
  end

  def refresh_product_rating_cache
    Product.refresh_rating_cache(product_id)
  end
end
