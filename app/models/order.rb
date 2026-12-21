class Order < ApplicationRecord
  belongs_to :user
  has_many :order_items, dependent: :destroy
  has_many :payments, dependent: :destroy
  has_many :refunds, through: :payments
  has_many :return_requests, dependent: :restrict_with_error

  # returned: the customer sent the item back and the admin accepted it (ReturnRequest#accept); the money goes back via a refund.
  enum :status, { pending: 0, paid: 1, shipped: 2, delivered: 3,completed: 4, canceled: 5, returned: 6 }
  # List of available couriers. It limits which couriers can be chosen when shipping an order,
  # and keeping it in a constant makes it easy to manage and update across the app.
  COURIERS = [ "JNE", "J&T Express", "SiCepat", "AnterAja", "Pos Indonesia", "Ninja Xpress" ].freeze

  # Refund statuses for orders whose money has been or is being returned. A failed refund has not paid anything out, so it is excluded.
  ACTIVE_REFUND_STATUSES = %w[requested succeeded].freeze
  # Order statuses that count as sales: already paid
  SOLD_STATUSES = %w[paid shipped delivered completed].freeze
  scope :sold, -> { where(status: SOLD_STATUSES).where.not(id: Refund.where(status: ACTIVE_REFUND_STATUSES).select(:order_id)) }

  # Orders within the last N days, counted by calendar date: today + the previous (N - 1) days,
  # starting at 00:00. So a 7-day period = exactly 7 bars in the chart.
  scope :within_days, ->(days) { where(created_at: (days - 1).days.ago.beginning_of_day..Time.current) }

  # Orders whose payment proof was submitted by the customer and not yet reviewed by an admin
  scope :awaiting_verification, -> { pending.where(id: Payment.submitted.select(:order_id)) }

  # Date bounds for the admin filter. A blank (nil) date means no bound.
  scope :from_date, ->(date) { date ? where(created_at: date.beginning_of_day..) : all }
  scope :until_date, ->(date) { date ? where(created_at: ..date.end_of_day) : all }



  # Orders the job completes by itself: shipped orders never marked delivered, older than auto_complete_days
  # (the fallback), or delivered orders older than delivered_complete_days. Orders with a return in progress are skipped.
  scope :auto_completable, -> {
    limits = Rails.configuration.x.returns
    shipped.where(shipped_at: ...limits.auto_complete_days.days.ago)
          .or(delivered.where(delivered_at: ...limits.delivered_complete_days.days.ago))
          .where.not(id: ReturnRequest.in_progress.select(:order_id))
  }

  # Search by order number (may be prefixed with #), customer name or email, or recipient name.
  def self.search(keyword)
    keyword = keyword.to_s.strip
    return all if keyword.blank?

    pattern = "%#{sanitize_sql_like(keyword)}%"
    conditions = "users.name ILIKE :q OR users.email_address ILIKE :q OR orders.recipient_name ILIKE :q"
    # the number is only matched when it is all digits (at most 9 digits so it does not exceed the integer limit)
    number = keyword.delete_prefix("#") # strip the # sign if present
    conditions += " OR orders.id = :id" if number.match?(/\A\d{1,9}\z/)

    joins(:user).where(conditions, q: pattern, id: number.to_i)
  end


  # Daily sales for the chart: an array with one hash per date, from oldest to today.
  # Dates without sales are still included (total 0) so the chart has no gaps.
  def self.daily_sales(days)
    # pluck fetches created_at and total of sold orders, which are then grouped by date so we can
    # compute the total sales and the number of orders per date.
    # pluck returns times in the Jakarta zone, so to_date already matches the date in Indonesia
    by_date = sold.within_days(days).pluck(:created_at, :total).group_by { |time, _total| time.to_date }

    # build an array of the wanted dates, from oldest to today. For each date, take the total sales and
    # order count from by_date. If there were no sales on that date, total = 0 and count = 0.
    (days - 1).downto(0).map do |days_back|
      date = Date.current - days_back # today minus days_back days: 0 = today, 1 = yesterday, etc.
      rows = by_date.fetch(date, [])
      { date: date, total: rows.sum { |_time, total| total }, count: rows.size }
    end
  end

  # Orders that are unpaid and past the deadline.
  # Orders whose payment proof is awaiting admin verification are excluded.
  scope :expired_unpaid, -> {
    pending
      .where(created_at: ...Rails.configuration.x.payment.deadline_hours.hours.ago)
      .where.not(id: Payment.submitted.select(:order_id))
  }

  # Inside the reminder window ("deadline - N hours" up to the deadline), not reminded yet,
  # and no transfer proof waiting for the admin (same rule as expired_unpaid).
  scope :needs_payment_reminder, -> {
    deadline = Rails.configuration.x.payment.deadline_hours
    before   = Rails.configuration.x.payment.reminder_hours_before
    next none unless before.positive? && before < deadline   # a window that makes no sense: no reminders

    pending
      .where(reminded_at: nil)
      .where(created_at: deadline.hours.ago..(deadline - before).hours.ago)
      .where.not(id: Payment.submitted.select(:order_id))
  }

  validates :recipient_name, :phone, :street, :city, :province, :postal_code, presence: true
  validates :invoice_number, uniqueness: true, allow_nil: true

  # The invoice number is assigned once, when the order is created, so it exists before payment and never
  # changes afterwards (paid, shipped, canceled). The invoice acts as a bill; its payment status is read from the order status.
  # after_create, not before_create: the number uses the id, which only exists after the order is saved.
  after_create :assign_invoice_number
  # only checked when an admin marks the order as shipped (save with context: :ship)
  validate :shipping_info_present, on: :ship


  def self.checkout(user:, cart:, address:)
   order= user.orders.build(
    recipient_name: address.recipient_name,
    phone: address.phone,
    street: address.street,
    city: address.city,
    province: address.province,
    postal_code: address.postal_code,
   )
   total = 0

  #  Lock the cart so two checkouts at the same time do not oversell the stock. The cart is locked first, then each product is locked in turn.
   cart.with_lock do
   items = cart.cart_items.includes(:product).order(:product_id).to_a

    if items.empty?
      order.errors.add(:base, "Keranjang kamu masih kosong.")
      raise ActiveRecord::Rollback
    end

    items.each do |item|
      product = item.product
      product.lock!

      if item.quantity > product.stock
        order.errors.add(:base, "Stok produk #{product.name} tidak cukup")
        raise ActiveRecord::Rollback
      end

      order.order_items.build(
        product: product,
        product_name: product.name,
        quantity: item.quantity,
        unit_price: product.price,
      )

      # the item fits, so reduce the product stock
      product.update!(stock: product.stock - item.quantity)
      total+= item.quantity * product.price
    end


      order.total = total
      order.save!

      cart.cart_items.destroy_all
  end
    # if order persisted means it was saved successfully
    if order.persisted?
      # notifier
      Notifier.call(:order_created, order)
    end
    order
  end

  # nil when the order may be submitted for return; otherwise the reason text.
  # A return can only be requested from a delivered order (completed is final), and there is no time window:
  # the order is finished by the customer or automatically, which ends the chance to return.
  def return_blocker
    return "Pengembalian hanya bisa diajukan setelah pesanan sampai." unless delivered? && delivered_at
    return "Pesanan ini tidak punya pembayaran yang lunas." unless payments.confirmed.exists?
    return "Dana pesanan ini sudah dikembalikan atau sedang diproses." if refunds.where(status: %i[requested succeeded]).exists?
    return "Pesanan ini sudah punya permintaan pengembalian." if active_return_request

    nil
  end

  # shipped -> delivered (admin). false if the order is not shipped.
  def deliver
    delivered = with_lock do
      next false unless shipped?   # `next` leaves the block with false; with_lock returns it

      update!(status: :delivered, delivered_at: Time.current)
      audit!("order.delivered")
      true
    end
    Notifier.call(:order_delivered, self) if delivered   # outside the lock, only on success
    delivered
  end

  # last day to finish or return; nil if the order was never marked delivered
  def return_deadline
    return nil unless delivered_at

    delivered_at + Rails.configuration.x.returns.delivered_complete_days.days
  end

  # when the job will complete the order by itself; nil if it never will
  def auto_complete_at
    if delivered?
      return_deadline
    elsif shipped? && shipped_at
      shipped_at + Rails.configuration.x.returns.auto_complete_days.days
    end
  end

  # true if the order may be finished now: shipped or delivered, and no return is running.
  # Used by finish_shipped (inside the lock) and by the views to show or hide the finish buttons.
  def completable?
    (shipped? || delivered?) && !return_in_progress?
  end

  # true if there is a return request in progress
  def return_in_progress? = return_requests.in_progress.exists?
    
  # the return request whose status is not canceled (also a rejected one: an order gets one request, except canceled ones)
  def active_return_request = return_requests.where.not(status: :canceled).first

  # the latest payment; nil if there is no payment yet
  def latest_payment
    payments.order(:created_at, :id).last
  end

  # true if the user has not paid and no payment has been accepted yet (so they can upload proof of payment),
  # or if the user paid but the payment was rejected (so they can upload proof again)
  def awaiting_payment?
   # the order is pending and the latest payment was rejected or failed: it counts as awaiting payment.
   # If there is no payment at all, the order also counts as awaiting payment.
   payment = latest_payment
   pending? && (payment.nil? || payment.rejected? || payment.failed? || payment.expired?)
  end

  # true if the customer has submitted proof of payment and the admin has not reviewed it yet.
  # The order status stays pending until the admin confirms, so this is read from the payments.
  def awaiting_verification?
    pending? && payments.any?(&:submitted?)
  end

  # payment deadline; once it has passed, the order is canceled automatically by ExpireUnpaidOrdersJob
  def payment_deadline
    created_at + Rails.configuration.x.payment.deadline_hours.hours
  end

  # --- Admin actions ------------------------------------------------------
  # All methods below return true on success, false if the
  # current order status does not allow the action.


  # paid -> shipped, with courier and tracking number
  def ship(courier:, tracking_number:)
    return false unless paid?

    assign_attributes(
      status: :shipped,
      courier: courier,
      tracking_number: tracking_number.to_s.strip,
      shipped_at: Time.current
    )
    # save and log in one transaction: a shipment without a log (or a log without a shipment) cannot happen
    shipped = transaction do
      saved = save(context: :ship)
      audit!("order.shipped", "courier" => courier, "tracking_number" => tracking_number.to_s.strip) if saved
      saved
    end

    # notifier
    Notifier.call(:order_shipped, self) if shipped
    shipped
  end

  # shipped / delivered -> completed, pressed by the customer ("Pesanan Selesai")
  def receive  = finish_shipped
  # shipped / delivered -> completed, by an admin ("Tandai selesai") or the auto-complete job.
  # false while a return is in progress (see completable?)
  def complete
   finish_shipped
  end

  # pending / paid -> canceled, stock is restored
  def cancel(gateway: Gateway.current)
    result = false
    charges = [] # paid charges are not canceled, but charges awaiting payment are canceled so they do not dangle
    new_refunds = []   # refunds created inside the lock; sent to the gateway after the lock is released

    # with_lock: locks this order's row, so two admins pressing
    # "Cancel" at the same time do not restore the stock twice
    with_lock do
      if pending? || paid?
        previous_status = status
        order_items.includes(:product).order(:product_id).each do |item|
          product = item.product
          product.lock! # lock so the product is not changed by another admin at the same time
          product.update!(stock: product.stock + item.quantity)
        end

        # cancel all payments awaiting payment so they do not dangle at the gateway. Paid ones are not canceled, but the order status still becomes canceled.
        payments.waiting.each do |payment|
          payment.update!(status: :canceled)
          # << appends to the array. Each canceled payment is added to charges so we can track which ones were canceled.
          charges << payment
        end

        # create a refund for every confirmed payment so the money goes back to the customer. Unpaid ones need no refund.
        payments.confirmed.each do |payment|
          new_refunds << Refund.request!(payment: payment, reason: "Pesanan dibatalkan")
        end

        canceled!
        audit!("order.canceled", "from" => previous_status, "refunds" => new_refunds.size)
        result = true
      end
    end

    # gateway calls after the lock is released; a failure here does not affect the order status, but is logged so an admin can check it.
    charges.each do |payment|
      gateway.cancel_charge(payment)
      rescue StandardError => e
        Rails.logger.error("[gateway] failed to cancel charge for payment #{payment.id}: #{e.class}: #{e.message}")
    end

    # enqueue a job to send the refund to the gateway. It runs after the lock is released so we do not wait inside the database transaction.
    new_refunds.each { |refund| SubmitRefundJob.perform_later(refund.id) if refund.payment.gateway? }

    result
  end

# The customer may cancel as long as there is no money or proof under review.
def cancelable_by_customer?
  pending? && (awaiting_payment? || latest_payment&.waiting? || false)
end

# Used by SendUnpaidRemindersJob. Re-checks on the locked row: the customer may have paid meanwhile.
def send_payment_reminder
  reminded = with_lock do
    next false unless Order.needs_payment_reminder.exists?(id: id)
    update!(reminded_at: Time.current)
    true
  end
  Notifier.call(:unpaid_reminder, self) if reminded
  reminded
end

# cancel if order expired with status payment unpaid
def cancel_if_expired
  canceled = with_lock { Order.expired_unpaid.exists?(id: id) && cancel }
  Notifier.call(:order_auto_canceled, self) if canceled
  canceled
end

  def invoiced? = invoice_number.present?

  private

  # Format: INV/20261202/000123 (order creation date in the Jakarta zone + order id, so it is unique without a separate counter)
  def assign_invoice_number
    update_column(:invoice_number, format("INV/%s/%06d", created_at.strftime("%Y%m%d"), id))
  end

  # Used by receive and complete: shipped / delivered -> completed, unless a return is in progress.
  # completable? is checked inside the lock so two presses at once cannot both complete the order.
  def finish_shipped
    with_lock do
      return false unless completable?
      update!(status: :completed, completed_at: Time.current)
      audit!("order.completed")
      true
    end
  end

  # Writes one audit entry about this order. Call it inside the transaction of the change it describes.
  def audit!(action, extra = {})
    AuditLog.record!(action, self, { "order_id" => id, "amount" => total }.merge(extra))
  end

  

# Ensures the chosen courier is in the COURIERS list and the tracking number is not blank.
# If either condition fails, an error message is added to the order.
def shipping_info_present
  errors.add(:base, "Kurir harus dipilih") unless COURIERS.include?(courier)
  errors.add(:base, "Nomor resi wajib diisi") if tracking_number.blank?
end
end
