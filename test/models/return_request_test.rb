require "test_helper"

class ReturnRequestTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    # an order that meets the return requirements: delivered (arrived) and paid through a confirmed payment
    @order   = create_delivered_order(user: @user, product: @product)
  end

  # valid request with one small PNG photo; attributes can be overridden
  def build_return_request(**attributes)
    photos = attributes.delete(:photos) { [ photo_file ] }
    return_request = ReturnRequest.new({ order: @order, user: @user, reason: "Barang rusak" }.merge(attributes))
    photos.each { |f| return_request.photos.attach(f) }
    return_request
  end

  def photo_file(content: "x", type: "image/png", name: "bukti.png")
    { io: StringIO.new(content), filename: name, content_type: type, identify: false }
  end

  test "a valid request is saved with status requested" do
    return_request = build_return_request
    assert return_request.save, return_request.errors.full_messages.to_sentence

    assert return_request.reload.requested?
    assert_equal 1, return_request.photos.count
  end

  test "the list of return reasons is exactly as in the spec" do
    assert_equal [ "Barang rusak", "Tidak sesuai deskripsi", "Salah kirim", "Jumlah kurang", "Lainnya" ],
                 ReturnRequest::REASONS
  end

  test "every reason in the list is accepted" do
    ReturnRequest::REASONS.each do |reason|
      return_request = build_return_request(reason: reason, description: "rinci")
      assert return_request.valid?, "reason #{reason} must be valid: #{return_request.errors.full_messages.to_sentence}"
    end
  end

  test "a reason outside the list is rejected" do
    return_request = build_return_request(reason: "Bosan")

    assert_not return_request.valid?
    assert return_request.errors[:reason].any?
  end

  test "a reason is required" do
    return_request = build_return_request(reason: nil)

    assert_not return_request.valid?
    assert return_request.errors[:reason].any?
  end

  test "a description is required when the reason is Lainnya" do
    return_request = build_return_request(reason: "Lainnya", description: "")

    assert_not return_request.valid?
    assert return_request.errors[:description].any?
  end

  test "a description is optional for reasons other than Lainnya" do
    assert build_return_request(reason: "Salah kirim", description: nil).valid?
  end

  # ---- photos ----

  test "no photo is rejected" do
    return_request = build_return_request(photos: [])

    assert_not return_request.valid?
    assert return_request.errors[:photos].any?
  end

  test "three photos are allowed" do
    assert build_return_request(photos: [ photo_file, photo_file(name: "b.png"), photo_file(name: "c.png") ]).valid?
  end

  test "four photos are rejected" do
    return_request = build_return_request(photos: Array.new(4) { |i| photo_file(name: "f#{i}.png") })

    assert_not return_request.valid?
    assert return_request.errors[:photos].any?
  end

  test "a photo that is not an image is rejected" do
    return_request = build_return_request(photos: [ photo_file(type: "application/pdf", name: "bukti.pdf") ])

    assert_not return_request.valid?
    assert return_request.errors[:photos].any?
  end

  test "JPG, PNG, dan WebP diterima" do
    { "image/jpeg" => "a.jpg", "image/png" => "a.png", "image/webp" => "a.webp" }.each do |type, name|
      assert build_return_request(photos: [ photo_file(type: type, name: name) ]).valid?, "#{type} must be accepted"
    end
  end

  test "a photo over 5 MB is rejected" do
    return_request = build_return_request(photos: [ photo_file(content: "x" * (5.megabytes + 1)) ])

    assert_not return_request.valid?
    assert return_request.errors[:photos].any?
  end

  test "a photo of exactly 5 MB is allowed" do
    assert build_return_request(photos: [ photo_file(content: "x" * 5.megabytes) ]).valid?
  end

  test "one bad photo among good ones makes the request rejected" do
    return_request = build_return_request(photos: [ photo_file, photo_file(type: "application/pdf", name: "x.pdf") ])

    assert_not return_request.valid?
  end

  # ---- one active request per order ----

  test "an order may only have one request that is not canceled" do
    build_return_request.save!

    assert_raises(ActiveRecord::RecordNotUnique) { build_return_request.save(validate: false) }
  end

  test "a canceled request does not block a new request" do
    first_request = build_return_request.tap(&:save!)
    first_request.update_columns(status: ReturnRequest.statuses[:canceled])

    second_request = build_return_request
    assert second_request.save, second_request.errors.full_messages.to_sentence
  end

  test "every status other than canceled blocks a new request" do
    first_request = build_return_request.tap(&:save!)

    (ReturnRequest.statuses.keys - [ "canceled" ]).each do |status|
      first_request.update_columns(status: ReturnRequest.statuses[status])

      assert_raises(ActiveRecord::RecordNotUnique, "status #{status} must block") do
        build_return_request.save(validate: false)
      end
    end
  end

  test "active_return_request ignores canceled requests" do
    assert_nil @order.active_return_request

    return_request = build_return_request.tap(&:save!)
    assert_equal return_request, @order.active_return_request

    return_request.update_columns(status: ReturnRequest.statuses[:canceled])
    assert_nil @order.reload.active_return_request
  end

  test "the order and the customer have their list of requests" do
    return_request = build_return_request.tap(&:save!)

    assert_includes @order.return_requests, return_request
    assert_includes @user.return_requests, return_request
  end

  test "an order that has a request cannot be silently deleted" do
    build_return_request.save!

    assert_not @order.destroy
  end

  # ---- submission requirements (stage 2, Task 2) ----

  test "cannot be created for an order that does not meet the requirements" do
    @order.update_columns(status: Order.statuses[:shipped])
    return_request = build_return_request

    assert_not return_request.valid?
    assert_includes return_request.errors[:base], "Pengembalian hanya bisa diajukan setelah pesanan sampai."
  end

  test "cannot be created for a completed order: completed is final" do
    @order.update_columns(status: Order.statuses[:completed], completed_at: Time.current)
    return_request = build_return_request

    assert_not return_request.valid?
    assert_includes return_request.errors[:base], "Pengembalian hanya bisa diajukan setelah pesanan sampai."
  end

  test "can be created however long ago the order was delivered" do
    @order.update_columns(delivered_at: 30.days.ago)

    assert build_return_request.valid?
  end

  test "cannot be created on behalf of another customer" do
    other_user = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    return_request = build_return_request(user: other_user)

    assert_not return_request.valid?
    assert_includes return_request.errors[:base], "Pesanan bukan milik pelanggan ini."
  end

  test "cannot be created a second time for the same order through validation" do
    build_return_request.save!
    second_request = build_return_request

    assert_not second_request.valid?
    assert_includes second_request.errors[:base], "Pesanan ini sudah punya permintaan pengembalian."
  end

  test "the requirements are not checked again when an existing request is changed" do
    return_request = build_return_request.tap(&:save!)
    @order.update_columns(status: Order.statuses[:completed]) # the order no longer qualifies

    assert return_request.update(status: :approved, admin_note: "Disetujui"),
           return_request.errors.full_messages.to_sentence
    assert return_request.reload.approved?
  end

  # ---- transitions: approve, reject, cancel (stage 3, Task 1) ----

  def create_request(status: :requested)
    build_return_request.tap(&:save!).tap do |return_request|
      return_request.update_columns(status: ReturnRequest.statuses[status]) unless status == :requested
    end
  end

  # an order may only have one active request, so tests that repeat clean up first
  def delete_return_requests
    ReturnRequest.where(order: @order).delete_all
  end

  def statuses_except(*excluded)
    ReturnRequest.statuses.keys.map(&:to_sym) - excluded
  end

  test "approve approves the request and sets the ship-back deadline" do
    return_request = create_request
    now   = Time.zone.local(2026, 12, 1, 10, 0, 0)

    travel_to(now) { assert return_request.approve(admin_note: "Silakan kirim barangnya") }

    return_request.reload
    assert return_request.approved?
    assert_equal now, return_request.approved_at
    assert_equal now + 7.days, return_request.ship_back_deadline
    assert_equal "Silakan kirim barangnya", return_request.admin_note
    assert_nil return_request.resolved_at
  end

  test "approve without a note is allowed" do
    return_request = create_request

    assert return_request.approve

    assert return_request.reload.approved?
    assert_nil return_request.admin_note
  end

  test "approve trims whitespace and stores a blank note as nil" do
    return_request = create_request

    return_request.approve(admin_note: "  Halo  ", internal_note: "   ")

    assert_equal "Halo", return_request.reload.admin_note
    assert_nil return_request.internal_note
  end

  test "approve from a status other than requested is rejected" do
    statuses_except(:requested).each do |status|
      return_request = create_request(status: status)

      assert_not return_request.approve, "approve must be false for #{status}"

      assert_includes return_request.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, return_request.reload.status
      assert_nil return_request.approved_at
      assert_nil return_request.ship_back_deadline
      delete_return_requests
    end
  end

  test "approve twice: the second is false and the ship-back deadline does not shift" do
    return_request = create_request
    now   = Time.zone.local(2026, 12, 1, 10, 0, 0)
    travel_to(now) { return_request.approve }

    travel_to(now + 1.day) { assert_not return_request.approve }

    assert_equal now, return_request.reload.approved_at
    assert_equal now + 7.days, return_request.ship_back_deadline
  end

  test "approve after the customer canceled fails" do
    return_request = create_request
    return_request.cancel

    assert_not return_request.approve
    assert return_request.reload.canceled?
    assert_nil return_request.approved_at
  end

  test "reject rejects with a note and sets resolved_at" do
    return_request = create_request
    now   = Time.zone.local(2026, 12, 1, 10, 0, 0)

    travel_to(now) { assert return_request.reject(admin_note: "Foto tidak menunjukkan kerusakan") }

    return_request.reload
    assert return_request.rejected?
    assert_equal "Foto tidak menunjukkan kerusakan", return_request.admin_note
    assert_equal now, return_request.resolved_at
    assert_nil return_request.approved_at
  end

  test "reject without a note is refused" do
    [ nil, "", "   " ].each do |note|
      return_request = create_request

      assert_not return_request.reject(admin_note: note), "note #{note.inspect} must be refused"

      assert_includes return_request.errors[:admin_note], "wajib diisi saat menolak"
      assert return_request.reload.requested?
      assert_nil return_request.resolved_at
      delete_return_requests
    end
  end

  test "reject from a status other than requested is refused" do
    statuses_except(:requested).each do |status|
      return_request = create_request(status: status)

      assert_not return_request.reject(admin_note: "Alasan"), "reject must be false for #{status}"

      assert_includes return_request.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, return_request.reload.status
      delete_return_requests
    end
  end

  test "cancel cancels requested and approved requests and sets resolved_at" do
    %i[requested approved].each do |status|
      return_request = create_request(status: status)

      assert return_request.cancel, "cancel must succeed from #{status}"

      assert return_request.reload.canceled?
      assert_not_nil return_request.resolved_at
      delete_return_requests
    end
  end

  test "cancel from any other status, including rejected and canceled, is refused" do
    statuses_except(:requested, :approved).each do |status|
      return_request = create_request(status: status)

      assert_not return_request.cancel, "cancel must be false for #{status}"

      assert_includes return_request.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, return_request.reload.status
      assert_nil return_request.resolved_at
      delete_return_requests
    end
  end

  test "internal_note is stored on approve and reject" do
    approved_request = create_request
    approved_request.approve(admin_note: "Silakan", internal_note: "Pelanggan langganan")
    assert_equal "Pelanggan langganan", approved_request.reload.internal_note

    delete_return_requests
    rejected_request = create_request
    rejected_request.reject(admin_note: "Tidak sesuai", internal_note: "Curiga penipuan")
    assert_equal "Curiga penipuan", rejected_request.reload.internal_note
  end

  test "transitions create no refund, change no stock, and do not change the order status" do
    orders = [ @order, create_delivered_order, create_delivered_order ]
    return_requests = orders.map { |o| create_return_request(o) }

    assert_no_difference -> { Refund.count } do
      return_requests[0].approve
      return_requests[1].reject(admin_note: "Ditolak")
      return_requests[2].cancel
    end

    assert_equal 3, @product.reload.stock
    orders.each { |o| assert o.reload.delivered?, "the order must stay delivered" }
  end

  # Two admins open the same page: the second object still "thinks" the status is requested.
  test "a stale object does not repeat the effect: the status is re-read inside the lock" do
    return_request = create_request
    stale_1 = ReturnRequest.find(return_request.id)
    stale_2 = ReturnRequest.find(return_request.id)
    stale_3 = ReturnRequest.find(return_request.id)
    now = Time.zone.local(2026, 12, 1, 10, 0, 0)

    travel_to(now) { assert stale_1.approve }

    travel_to(now + 2.days) do
      assert_not stale_2.approve, "a second approve from a stale object must be refused"
      assert_not stale_3.reject(admin_note: "Terlambat"), "reject from a stale object must be refused"
    end

    return_request.reload
    assert return_request.approved?
    assert_equal now, return_request.approved_at
    assert_equal now + 7.days, return_request.ship_back_deadline
    assert_nil return_request.resolved_at
  end

  test "a stale object cannot cancel a request that has already been rejected" do
    return_request = create_request
    stale = ReturnRequest.find(return_request.id)
    return_request.reject(admin_note: "Ditolak")

    assert_not stale.cancel

    assert return_request.reload.rejected?
  end

  # ---- return tracking number: ship_back (stage 4, Task 1) ----

  def create_approved(time: nil)
    return_request = create_request
    if time
      travel_to(time) { return_request.approve }
    else
      return_request.approve
    end
    return_request.reload
  end

  test "ship_back sets the courier, tracking number, and shipping time" do
    return_request = create_approved

    assert return_request.ship_back(courier: "JNE", tracking_number: "  JNE123456  "),
           return_request.errors.full_messages.to_sentence

    return_request.reload
    assert return_request.shipped_back?
    assert_equal "JNE", return_request.return_courier
    assert_equal "JNE123456", return_request.return_tracking_number
    assert_in_delta Time.current, return_request.shipped_back_at, 5.seconds
    assert_nil return_request.resolved_at
  end

  test "ship_back accepts every courier in the list" do
    Order::COURIERS.each do |courier|
      return_request = create_approved

      assert return_request.ship_back(courier: courier, tracking_number: "RESI1"), "courier #{courier} must be accepted"
      delete_return_requests
    end
  end

  test "ship_back rejects a courier outside the list" do
    [ "Kurir Gelap", "", nil ].each do |courier|
      return_request = create_approved

      assert_not return_request.ship_back(courier: courier, tracking_number: "RESI1"), "courier #{courier.inspect} must be rejected"

      assert return_request.errors[:return_courier].any?
      assert return_request.reload.approved?
      assert_nil return_request.return_courier
      assert_nil return_request.shipped_back_at
      delete_return_requests
    end
  end

  test "ship_back rejects a blank or whitespace-only tracking number" do
    [ nil, "", "   " ].each do |tracking|
      return_request = create_approved

      assert_not return_request.ship_back(courier: "JNE", tracking_number: tracking), "tracking number #{tracking.inspect} must be rejected"

      assert return_request.errors[:return_tracking_number].any?
      assert return_request.reload.approved?
      assert_nil return_request.return_tracking_number
      delete_return_requests
    end
  end

  test "ship_back from a status other than approved is rejected" do
    statuses_except(:approved).each do |status|
      return_request = create_request(status: status)

      assert_not return_request.ship_back(courier: "JNE", tracking_number: "RESI1"), "ship_back must be false for #{status}"

      assert_includes return_request.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, return_request.reload.status
      assert_nil return_request.shipped_back_at
      delete_return_requests
    end
  end

  test "ship_back before the deadline succeeds" do
    start_time       = Time.zone.local(2026, 12, 1, 10, 0, 0)
    return_request = create_approved(time: start_time)
    deadline      = return_request.ship_back_deadline

    travel_to(deadline - 1.second) { assert return_request.ship_back(courier: "JNE", tracking_number: "RESI1") }
  end

  test "ship_back exactly at the deadline still succeeds" do
    return_request = create_approved(time: Time.zone.local(2026, 12, 1, 10, 0, 0))

    travel_to(return_request.ship_back_deadline) { assert return_request.ship_back(courier: "JNE", tracking_number: "RESI1") }
  end

  test "ship_back after the deadline is rejected" do
    return_request = create_approved(time: Time.zone.local(2026, 12, 1, 10, 0, 0))

    travel_to(return_request.ship_back_deadline + 1.second) do
      assert_not return_request.ship_back(courier: "JNE", tracking_number: "RESI1")
    end

    assert_includes return_request.errors[:base], "Batas pengiriman barang sudah lewat."
    assert return_request.reload.approved?
    assert_nil return_request.return_tracking_number
    assert_nil return_request.shipped_back_at
  end

  test "ship_back twice: the second is false and the tracking number does not change" do
    return_request = create_approved
    return_request.ship_back(courier: "JNE", tracking_number: "PERTAMA")

    assert_not return_request.ship_back(courier: "SiCepat", tracking_number: "KEDUA")

    assert_equal "JNE", return_request.reload.return_courier
    assert_equal "PERTAMA", return_request.return_tracking_number
  end

  test "a stale object cannot submit a tracking number for a request that has already been canceled" do
    return_request = create_approved
    stale = ReturnRequest.find(return_request.id)
    return_request.cancel

    assert_not stale.ship_back(courier: "JNE", tracking_number: "RESI1")

    assert return_request.reload.canceled?
    assert_nil return_request.return_tracking_number
  end

  test "the customer cannot cancel after the item has been shipped back" do
    return_request = create_approved
    return_request.ship_back(courier: "JNE", tracking_number: "RESI1")

    assert_not return_request.cancel

    assert return_request.reload.shipped_back?
    assert_nil return_request.resolved_at
  end

  test "ship_back creates no refund, changes no stock, and does not change the order status" do
    return_request = create_approved

    assert_no_difference -> { Refund.count } do
      return_request.ship_back(courier: "JNE", tracking_number: "RESI1")
    end

    assert_equal 3, @product.reload.stock
    assert @order.reload.delivered?
  end

  # ---- item inspection: accept, reject_item, mark_not_received (stage 5, Task 2) ----

  DECISIONS = %i[accept reject_item mark_not_received].freeze

  # an order with two different items (quantity 1 and 2) so stock per item can be tested
  def add_second_item
    @product2 = Product.create!(name: "Produk B", price: 5_000, stock: 5)
    @order.order_items.create!(product: @product2, product_name: @product2.name, quantity: 2, unit_price: 5_000)
  end

  def create_shipped_back
    return_request = create_request
    return_request.approve
    return_request.ship_back(courier: "JNE", tracking_number: "RESI1")
    return_request.reload
  end

  def payment = @order.payments.confirmed.first

  def stock = [ @product.reload.stock, (@product2&.reload&.stock) ]

  test "accept increases the stock of each item by its quantity" do
    add_second_item
    return_request = create_shipped_back

    assert return_request.accept(admin_note: "Barang layak"), return_request.errors.full_messages.to_sentence

    assert_equal [ 4, 7 ], stock
  end

  test "accept creates one full refund for the confirmed payment and links it" do
    return_request = create_shipped_back

    assert_difference -> { Refund.count }, 1 do
      return_request.accept(admin_note: "Barang layak")
    end

    refund = return_request.reload.refund
    assert_not_nil refund
    assert_equal payment, refund.payment
    assert_equal @order, refund.order
    assert_equal 10_000, refund.amount
    assert_equal "Retur disetujui", refund.reason
    assert refund.requested?
  end

  test "accept sets the status, times, and notes" do
    return_request = create_shipped_back

    return_request.accept(admin_note: "Barang layak", internal_note: "Kondisi mulus")

    return_request.reload
    assert return_request.accepted?
    assert_in_delta Time.current, return_request.received_at, 5.seconds
    assert_in_delta Time.current, return_request.resolved_at, 5.seconds
    assert_equal "Barang layak", return_request.admin_note
    assert_equal "Kondisi mulus", return_request.internal_note
  end

  test "accept for a gateway payment schedules SubmitRefundJob" do
    return_request = create_shipped_back

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      return_request.accept(admin_note: "Barang layak")
    end

    assert_enqueued_with(job: SubmitRefundJob, args: [ return_request.reload.refund.id ])
  end

  test "accept for a manual payment does not schedule SubmitRefundJob" do
    payment.update_columns(channel: Payment.channels[:manual])
    return_request = create_shipped_back

    assert_no_enqueued_jobs only: SubmitRefundJob do
      assert return_request.accept(admin_note: "Barang layak")
    end

    assert return_request.reload.refund.requested?
  end

  test "accept marks the order as returned and keeps delivered_at" do
    return_request = create_shipped_back
    delivered_at = @order.reload.delivered_at

    return_request.accept(admin_note: "Barang layak")

    assert @order.reload.returned?
    assert_equal delivered_at, @order.delivered_at
    assert_nil @order.completed_at, "a returned order was never completed"
  end

  # Owner's decision 2026-12-11, Task 4: a request that was already running for an order that is completed
  # (from before completed became final) is still allowed to finish.
  test "accept still works for a request on a legacy completed order" do
    return_request = create_shipped_back
    @order.update_columns(status: Order.statuses[:completed], completed_at: 2.days.ago)

    assert return_request.accept(admin_note: "Barang layak"), return_request.errors.full_messages.to_sentence
    assert @order.reload.returned?
    assert return_request.reload.accepted?
    assert_equal 4, @product.reload.stock, "stock is restored"
    assert_not_nil return_request.refund
  end

  test "accept is refused when the order is neither delivered nor completed" do
    %i[pending paid shipped canceled returned].each do |status|
      delete_return_requests
      @order.update_columns(status: Order.statuses[:delivered]) # back to a state in which a request can be created
      return_request = create_shipped_back
      @order.update_columns(status: Order.statuses[status])
      stock = @product.reload.stock

      assert_no_difference -> { Refund.count } do
        assert_not return_request.accept(admin_note: "Barang layak"), "accept must be refused for order #{status}"
      end

      assert_includes return_request.errors[:base], "Status pesanan tidak memungkinkan pengembalian."
      assert return_request.reload.shipped_back?, "the request must stay shipped_back for order #{status}"
      assert_equal status.to_s, @order.reload.status
      assert_equal stock, @product.reload.stock, "stock must not change for order #{status}"
    end
  end

  test "a request that ends without a refund leaves the order delivered" do
    {
      rejected:       -> { create_return_request(@order, status: :requested).reject(admin_note: "Tidak layak") },
      canceled:       -> { create_return_request(@order, status: :requested).cancel },
      expired:        -> { create_return_request(@order, status: :approved).tap { |r| r.update_columns(ship_back_deadline: 1.day.ago) }.expire },
      item_rejected:  -> { create_shipped_back.reject_item(admin_note: "Rusak") },
      not_received:   -> { create_shipped_back.mark_not_received(admin_note: "Tidak sampai") }
    }.each do |ending, action|
      delete_return_requests

      assert action.call, "#{ending} must succeed"
      assert @order.reload.delivered?, "the order must stay delivered after #{ending}"
      assert_nil @order.completed_at
    end
  end

  %i[reject_item mark_not_received].each do |decision|
    test "#{decision} leaves the order delivered" do
      return_request = create_shipped_back

      assert return_request.public_send(decision, admin_note: "Catatan"), return_request.errors.full_messages.to_sentence
      assert @order.reload.delivered?
    end
  end

  test "accept twice: stock increases once and there is only one refund" do
    add_second_item
    return_request = create_shipped_back
    return_request.accept(admin_note: "Barang layak")

    assert_no_difference -> { Refund.count } do
      assert_not return_request.accept(admin_note: "Barang layak lagi")
    end

    assert_equal [ 4, 7 ], stock
    assert_includes return_request.errors[:base], "Permintaan ini sudah diproses."
  end

  test "a stale object cannot accept again" do
    add_second_item
    return_request = create_shipped_back
    stale = ReturnRequest.find(return_request.id)
    return_request.accept(admin_note: "Admin pertama")

    assert_no_difference -> { Refund.count } do
      assert_not stale.accept(admin_note: "Admin kedua")
    end

    assert_equal [ 4, 7 ], stock
    assert_equal "Admin pertama", return_request.reload.admin_note
  end

  test "accept without a confirmed payment is rejected entirely: stock, refund, and status do not change" do
    add_second_item
    return_request = create_shipped_back
    payment.update_columns(status: Payment.statuses[:rejected])

    assert_no_enqueued_jobs only: SubmitRefundJob do
      assert_no_difference -> { Refund.count } do
        assert_not return_request.accept(admin_note: "Barang layak")
      end
    end

    assert_includes return_request.errors[:base], "Pesanan ini tidak punya pembayaran yang lunas."
    assert_equal [ 3, 5 ], stock
    assert return_request.reload.shipped_back?
    assert @order.reload.delivered?
    assert_nil return_request.refund_id
    assert_nil return_request.resolved_at
  end

  test "an accept that fails midway rolls back all changes including stock" do
    add_second_item
    return_request = create_shipped_back
    payment.update_columns(amount: 0) # Refund.request! will fail validation after the stock has been counted

    assert_no_difference -> { Refund.count } do
      assert_raises(ActiveRecord::RecordInvalid) { return_request.accept(admin_note: "Barang layak") }
    end

    assert_equal [ 3, 5 ], stock, "stock must return to what it was"
    assert return_request.reload.shipped_back?
    assert @order.reload.delivered?, "the order status must roll back too"
  end

  test "accept when an active refund already exists does not create a second refund" do
    return_request = create_shipped_back
    existing = Refund.request!(payment: payment, reason: "Refund lain")

    assert_no_difference -> { Refund.count } do
      assert return_request.accept(admin_note: "Barang layak")
    end

    assert_equal existing.id, return_request.reload.refund_id
    assert_equal 4, @product.reload.stock, "the item still goes back into stock"
  end

  test "an old failed refund does not block a new refund" do
    return_request = create_shipped_back
    old_refund = Refund.request!(payment: payment, reason: "Lama")
    old_refund.update!(status: :failed)

    assert_difference -> { Refund.count }, 1 do
      assert return_request.accept(admin_note: "Barang layak")
    end

    new_refund = return_request.reload.refund
    assert_not_equal old_refund.id, new_refund.id
    assert new_refund.requested?
  end

  test "reject_item marks the item as unfit with no stock and no refund" do
    add_second_item
    return_request = create_shipped_back

    assert_no_difference -> { Refund.count } do
      assert return_request.reject_item(admin_note: "Layar retak karena jatuh", internal_note: "Foto disimpan")
    end

    return_request.reload
    assert return_request.item_rejected?
    assert_equal "Layar retak karena jatuh", return_request.admin_note
    assert_equal "Foto disimpan", return_request.internal_note
    assert_in_delta Time.current, return_request.received_at, 5.seconds
    assert_in_delta Time.current, return_request.resolved_at, 5.seconds
    assert_nil return_request.refund_id
    assert_equal [ 3, 5 ], stock
    assert @order.reload.delivered?
  end

  test "mark_not_received closes the request with no stock, no refund, and no received_at" do
    add_second_item
    return_request = create_shipped_back

    assert_no_difference -> { Refund.count } do
      assert return_request.mark_not_received(admin_note: "Paket tidak pernah tiba", internal_note: "Resi palsu")
    end

    return_request.reload
    assert return_request.not_received?
    assert_equal "Paket tidak pernah tiba", return_request.admin_note
    assert_equal "Resi palsu", return_request.internal_note
    assert_nil return_request.received_at
    assert_in_delta Time.current, return_request.resolved_at, 5.seconds
    assert_nil return_request.refund_id
    assert_equal [ 3, 5 ], stock
    assert @order.reload.delivered?
  end

  test "all three decisions require a note for the customer" do
    add_second_item
    return_request = create_shipped_back

    DECISIONS.each do |decision|
      [ nil, "", "   " ].each do |note|
        assert_no_difference -> { Refund.count } do
          assert_not return_request.public_send(decision, admin_note: note), "#{decision} with note #{note.inspect} must be rejected"
        end

        assert_includes return_request.errors[:admin_note], "wajib diisi untuk keputusan pemeriksaan"
        assert return_request.reload.shipped_back?
        assert_equal [ 3, 5 ], stock
      end
    end
  end

  test "all three decisions are valid only from shipped_back" do
    add_second_item

    DECISIONS.each do |decision|
      statuses_except(:shipped_back).each do |status|
        return_request = create_request(status: status)

        assert_no_difference -> { Refund.count } do
          assert_not return_request.public_send(decision, admin_note: "Catatan"), "#{decision} must be false for #{status}"
        end

        assert_includes return_request.errors[:base], "Permintaan ini sudah diproses."
        assert_equal status.to_s, return_request.reload.status
        assert_equal [ 3, 5 ], stock
        delete_return_requests
      end
    end
  end

  test "deciding twice on the same request: the second is rejected" do
    return_request = create_shipped_back
    return_request.mark_not_received(admin_note: "Tidak sampai")

    assert_not return_request.accept(admin_note: "Ternyata ada")
    assert_not return_request.reject_item(admin_note: "Ternyata rusak")

    assert return_request.reload.not_received?
    assert_equal 3, @product.reload.stock
  end

  test "there are no transitions out of accepted, item_rejected, and not_received" do
    %i[accepted item_rejected not_received].each do |status|
      return_request = create_request(status: status)

      assert_not return_request.cancel, "cancel from #{status}"
      assert_not return_request.approve, "approve from #{status}"
      assert_not return_request.reject(admin_note: "x"), "reject from #{status}"
      assert_not return_request.ship_back(courier: "JNE", tracking_number: "R1"), "ship_back from #{status}"

      assert_equal status.to_s, return_request.reload.status
      delete_return_requests
    end
  end

  test "internal_note is stored on all three decisions" do
    # accept goes last: after that the order has a refund, so a new return cannot be requested
    DECISIONS.reverse_each do |decision|
      return_request = create_shipped_back

      return_request.public_send(decision, admin_note: "Catatan", internal_note: "Rahasia #{decision}")

      assert_equal "Rahasia #{decision}", return_request.reload.internal_note
      delete_return_requests
    end
  end

  # ---- expiry: expirable and expire (stage 6, Task 1) ----

  def create_approved_at_start
    create_approved(time: Time.zone.local(2026, 12, 1, 10, 0, 0))
  end

  test "expirable includes approved requests whose ship-back deadline has passed" do
    return_request = create_approved_at_start

    travel_to(return_request.ship_back_deadline + 1.second) do
      assert_includes ReturnRequest.expirable, return_request
    end
  end

  test "expirable excludes requests whose deadline has not passed" do
    return_request = create_approved_at_start

    travel_to(return_request.ship_back_deadline - 1.second) do
      assert_not_includes ReturnRequest.expirable, return_request
    end
  end

  test "exactly at the deadline the request is not yet expirable" do
    return_request = create_approved_at_start

    travel_to(return_request.ship_back_deadline) do
      assert_not_includes ReturnRequest.expirable, return_request
    end
  end

  test "expirable excludes statuses other than approved even if the deadline has passed" do
    statuses_except(:approved).each do |status|
      return_request = create_request(status: status)
      return_request.update_columns(ship_back_deadline: 1.day.ago)

      assert_not_includes ReturnRequest.expirable, return_request, "status #{status} must not be included"
      delete_return_requests
    end
  end

  test "expire turns a late approved request into expired and sets resolved_at" do
    return_request = create_approved_at_start
    now   = return_request.ship_back_deadline + 1.hour

    travel_to(now) { assert return_request.expire, return_request.errors.full_messages.to_sentence }

    return_request.reload
    assert return_request.expired?
    assert_equal now, return_request.resolved_at
  end

  test "expire before the deadline is rejected" do
    return_request = create_approved_at_start

    travel_to(return_request.ship_back_deadline - 1.minute) do
      assert_not return_request.expire
    end

    assert_includes return_request.errors[:base], "Batas kirim balik belum lewat."
    assert return_request.reload.approved?
    assert_nil return_request.resolved_at
  end

  test "expire exactly at the deadline is rejected" do
    return_request = create_approved_at_start

    travel_to(return_request.ship_back_deadline) { assert_not return_request.expire }

    assert return_request.reload.approved?
  end

  test "expire from a status other than approved is rejected" do
    statuses_except(:approved).each do |status|
      return_request = create_request(status: status)
      return_request.update_columns(ship_back_deadline: 1.day.ago) # deadline passed: it must be the status that rejects, not the time

      assert_not return_request.expire, "expire must be false for #{status}"

      assert_includes return_request.errors[:base], "Permintaan ini sudah diproses."
      assert_equal status.to_s, return_request.reload.status
      delete_return_requests
    end
  end

  test "expire sets no note, creates no refund, and changes neither stock nor order status" do
    return_request = create_approved_at_start

    assert_no_difference -> { Refund.count } do
      travel_to(return_request.ship_back_deadline + 1.hour) { return_request.expire }
    end

    assert_nil return_request.reload.admin_note
    assert_nil return_request.refund_id
    assert_equal 3, @product.reload.stock
    assert @order.reload.delivered?
  end

  test "stale object: the job cannot expire a request that has just been shipped back" do
    return_request = create_approved_at_start
    stale = ReturnRequest.find(return_request.id)

    travel_to(return_request.ship_back_deadline - 1.minute) do
      assert return_request.ship_back(courier: "JNE", tracking_number: "RESI1")
    end

    travel_to(return_request.ship_back_deadline + 1.hour) do
      assert_not stale.expire, "the stale object still thinks its status is approved"
    end

    assert return_request.reload.shipped_back?
    assert_nil return_request.resolved_at
  end

  test "stale object: a tracking number after the request expired is rejected" do
    return_request = create_approved_at_start
    stale = ReturnRequest.find(return_request.id)

    travel_to(return_request.ship_back_deadline + 1.hour) { return_request.expire }

    travel_to(return_request.ship_back_deadline - 1.minute) do
      assert_not stale.ship_back(courier: "JNE", tracking_number: "RESI1")
    end

    assert return_request.reload.expired?
    assert_nil return_request.return_tracking_number
  end

  test "there are no transitions out of expired" do
    return_request = create_approved_at_start
    travel_to(return_request.ship_back_deadline + 1.hour) { return_request.expire }
    return_request.reload

    assert_not return_request.cancel
    assert_not return_request.approve
    assert_not return_request.reject(admin_note: "x")
    assert_not return_request.ship_back(courier: "JNE", tracking_number: "R1")
    assert_not return_request.accept(admin_note: "x")
    assert_not return_request.reject_item(admin_note: "x")
    assert_not return_request.mark_not_received(admin_note: "x")
    assert_not return_request.expire

    assert return_request.reload.expired?
  end

  test "an order with an expired request cannot be submitted for return again" do
    return_request = create_approved_at_start
    travel_to(return_request.ship_back_deadline + 1.hour) { return_request.expire }

    assert_equal "Pesanan ini sudah punya permintaan pengembalian.", @order.reload.return_blocker
  end

  # ---- awaiting_admin (stage 6, Task 2) ----

  test "awaiting_admin includes only requested and shipped_back" do
    ReturnRequest.statuses.each_key do |status|
      return_request = create_request(status: status.to_sym)

      if %w[requested shipped_back].include?(status)
        assert_includes ReturnRequest.awaiting_admin, return_request, "#{status} awaits admin"
      else
        assert_not_includes ReturnRequest.awaiting_admin, return_request, "#{status} does not await admin"
      end
      delete_return_requests
    end
  end

  # ---- return in progress (pesanan sampai, Task 1) ----
  # requested, approved, shipped_back: the return is still running, so the order may not be completed.

  test "IN_PROGRESS_STATUSES is exactly requested, approved and shipped_back" do
    assert_equal %w[requested approved shipped_back], ReturnRequest::IN_PROGRESS_STATUSES
  end

  test "in_progress holds only requested, approved and shipped_back" do
    by_status = ReturnRequest.statuses.keys.index_with do |status|
      order = create_delivered_order
      create_return_request(order, status: status.to_sym)
    end

    expected = by_status.values_at("requested", "approved", "shipped_back").map(&:id).sort
    assert_equal expected, ReturnRequest.in_progress.order(:id).ids
  end

  test "return_in_progress? follows the request status" do
    assert_not @order.return_in_progress?, "without a request"

    ReturnRequest.statuses.each_key do |status|
      create_return_request(@order, status: status.to_sym)
      expected = %w[requested approved shipped_back].include?(status)

      assert_equal expected, @order.return_in_progress?, "status #{status}"
      delete_return_requests
    end
  end
end
