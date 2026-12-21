class ReturnRequest < ApplicationRecord
  belongs_to :order
  belongs_to :user
  belongs_to :refund, optional: true
  has_many_attached :photos

  IN_PROGRESS_STATUSES = %w[requested approved shipped_back].freeze
  # Return reasons as a constant, to make data analysis easier. "Lainnya" (Other) covers reasons not in this list.
  REASONS = [ "Barang rusak", "Tidak sesuai deskripsi", "Salah kirim", "Jumlah kurang", "Lainnya" ].freeze
  enum :status, { requested: 0, approved: 1, shipped_back: 2, accepted: 3, rejected: 4,
                  item_rejected: 5, expired: 6, canceled: 7, not_received: 8 }

  # Scope for all return requests that can expire
  scope :expirable, -> { approved.where(ship_back_deadline: ...Time.current) }

  scope :in_progress, -> { where(status: IN_PROGRESS_STATUSES) }

  # the two statuses awaiting an admin decision
  scope :awaiting_admin, -> { where(status: %i[requested shipped_back]) }

  validates :reason, inclusion: { in: REASONS }
  validates :description, presence: true, if: -> { reason == "Lainnya" }
  validate :photos_must_be_valid
  # The conditions come from Order#return_blocker; the order owner must also be the customer who submits the request.
  validate :order_must_be_returnable, on: :create


  # requested -> approved
  def approve(admin_note: nil, internal_note: nil)
    approved = transition(from: %i[requested]) do
      now = Time.current
      note = admin_note.to_s.strip.presence
      update!(status: :approved, approved_at: now,
              ship_back_deadline: now + Rails.configuration.x.returns.ship_back_days.days,
              admin_note: note, internal_note: internal_note.to_s.strip.presence)
      audit!("return.approved", "note" => note) # inside the transition: same lock, same transaction
    end
    Notifier.call(:return_approved, self) if approved
    approved
  end

  # requested -> rejected; a note for the customer is required
  def reject(admin_note:, internal_note: nil)
    note = admin_note.to_s.strip
    if note.blank?
      errors.add(:admin_note, "wajib diisi saat menolak")
      return false
    end

    result = transition(from: %i[requested]) do
      update!(status: :rejected, admin_note: note, internal_note: internal_note.to_s.strip.presence, resolved_at: Time.current)
      audit!("return.rejected", "note" => note)
    end
    Notifier.call(:return_rejected, self) if result
    result
  end

  # requested / approved -> canceled
  def cancel
    transition(from: %i[requested approved]) { update!(status: :canceled, resolved_at: Time.current) }
  end

  # approved -> shipped_back
  def ship_back(courier:, tracking_number:)
    tracking = tracking_number.to_s.strip
    errors.add(:return_courier, "tidak valid") unless Order::COURIERS.include?(courier)
    errors.add(:return_tracking_number, "wajib diisi") if tracking.blank?
    return false if errors.any?

    transition(from: %i[approved]) do
      if ship_back_deadline < Time.current
        errors.add(:base, "Batas pengiriman barang sudah lewat.")
        next false
      end

      update!(status: :shipped_back, shipped_back_at: Time.current, return_courier: courier, return_tracking_number: tracking)
      end
  end


  # shipped_back -> accepted: stock is restored once, the refund is created, and the order becomes returned, in a single transaction
  def accept(admin_note:, internal_note: nil)
    return false unless inspection_note?(admin_note)

    refund = nil
    result = transition(from: %i[shipped_back]) do
      payment = order.payments.confirmed.order(:id).last
      unless payment
        errors.add(:base, "Pesanan ini tidak punya pembayaran yang lunas.")
        next false
      end

      order.with_lock do
        unless order.delivered? || order.completed?
          errors.add(:base, "Status pesanan tidak memungkinkan pengembalian.")
          next false
        end
        order.order_items.includes(:product).order(:product_id).each do |item|
          product = item.product
          product.lock!
          product.update!(stock: product.stock + item.quantity)
        end

        refund = Refund.request!(payment: payment, reason: "Retur disetujui")
        order.returned!
        now = Time.current
        update!(status: :accepted, refund: refund, received_at: now, resolved_at: now,
                admin_note: admin_note.to_s.strip, internal_note: internal_note.to_s.strip.presence)
        # last, so it is only written when everything above worked (the refund request logs itself)
        audit!("return.accepted", "note" => admin_note.to_s.strip)
      end
    end

    SubmitRefundJob.perform_later(refund.id) if result && refund.payment.gateway?
    Notifier.call(:return_accepted, self) if result
    result
  end

  # shipped_back -> item_rejected: the item arrived but is not acceptable
  def reject_item(admin_note:, internal_note: nil)
    return false unless inspection_note?(admin_note)

    item_rejected = transition(from: %i[shipped_back]) do
      now = Time.current
      update!(status: :item_rejected, received_at: now, resolved_at: now,
              admin_note: admin_note.to_s.strip, internal_note: internal_note.to_s.strip.presence)
      audit!("return.item_rejected", "note" => admin_note.to_s.strip)
    end
    Notifier.call(:return_item_rejected, self) if item_rejected
    item_rejected
  end

  # shipped_back -> not_received: the item never arrived
  def mark_not_received(admin_note:, internal_note: nil)
    return false unless inspection_note?(admin_note)

    not_received = transition(from: %i[shipped_back]) do
      update!(status: :not_received, resolved_at: Time.current,
              admin_note: admin_note.to_s.strip, internal_note: internal_note.to_s.strip.presence)
      audit!("return.not_received", "note" => admin_note.to_s.strip)
    end
    Notifier.call(:return_not_received, self) if not_received
    not_received
  end

  # approved -> expired: the item was not sent back before the deadline
  def expire
    transition(from: %i[approved]) do
      unless ship_back_deadline < Time.current
        errors.add(:base, "Batas kirim balik belum lewat.")
        next false
      end

      update!(status: :expired, resolved_at: Time.current)
    end
  end

  private

  # validates that an inspection note is required for inspection decisions (accept, reject_item, not_received)
  def inspection_note?(admin_note)
    return true if admin_note.to_s.strip.present?

    errors.add(:admin_note, "wajib diisi untuk keputusan pemeriksaan")
    false
  end

  # Single entry point for all transitions: lock the row, re-read its status, and run the block only if the transition is allowed.
  def transition(from:)
    allowed = false
    result = true
    with_lock do
      allowed = from.map(&:to_s).include?(status)
      result = yield if allowed
    end
    errors.add(:base, "Permintaan ini sudah diproses.") unless allowed
    allowed && result != false
  end

  # validates the return photos: at least 1, at most 3, JPG/PNG/WebP format, at most 5 MB per photo
  def photos_must_be_valid
    attached_photos = photos.attachments
    errors.add(:photos, "minimal 1 foto") if attached_photos.empty?
    errors.add(:photos, "maksimal 3 foto") if attached_photos.size > 3
    attached_photos.each do |photo|
      errors.add(:photos, "harus berformat JPG, PNG, atau WebP") unless %w[image/jpeg image/png image/webp].include?(photo.content_type)
      errors.add(:photos, "maksimal 5 MB per foto") if photo.byte_size > 5.megabytes
    end
  end

  # validates that the order can be returned: it is delivered, paid, not refunded, and has no other request (see Order#return_blocker)
  def order_must_be_returnable
    return errors.add(:base, "Pesanan bukan milik pelanggan ini.") if order && order.user_id != user_id

    blocker = order&.return_blocker
    errors.add(:base, blocker) if blocker
  end

  def audit!(action, extra = {})
    AuditLog.record!(action, self, { "order_id" => order_id, "user_id" => user_id }.merge(extra))
  end
end
