class Category < ApplicationRecord
  # Validates that the category name is present and unique.
  validates :name, presence: true, uniqueness: true
  # A category can have many products. If the category is deleted, its products are kept
  # and their category_id column is set to null.
  has_many :products, dependent: :nullify

  AUDITED_FIELDS = %w[name].freeze

  # Writes one audit entry about this category. Public because the admin controller calls the two methods below.
  def audit!(action, extra = {})
    AuditLog.record!(action, self, extra)
  end

  # Call right after a successful save, in the same transaction. A new record writes category.created, an
  # existing one category.updated, and a save that did not change the name writes nothing.
  def audit_save!
    changes = saved_changes.slice(*AUDITED_FIELDS)
    return if changes.empty?

    if previously_new_record?
      # a brand new category has no "old" name
      audit!("category.created", "changes" => changes.transform_values { |(_, new_value)| [ nil, new_value ] })
    else
      audit!("category.updated", "changes" => changes)
    end
  end

  # Call after a successful destroy, in the same transaction. The name is copied into the entry because the
  # category is gone. products_count is how many products just lost this category (counted BEFORE the destroy,
  # because afterwards nothing links to it any more).
  def audit_destroy!(products_count)
    audit!("category.deleted", "changes" => AUDITED_FIELDS.index_with { |field| [ self[field], nil ] },
                               "products" => products_count)
  end
end
