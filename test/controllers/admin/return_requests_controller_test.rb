require "test_helper"

class Admin::ReturnRequestsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @admin          = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user           = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product        = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order          = create_completed_order
    @return_request = create_return_request(@order)
    sign_in_as @admin
  end

  test "admin approves the request" do
    patch approve_admin_return_request_path(@return_request),
          params: { admin_note: "Silakan kirim barangnya", internal_note: "Pelanggan langganan" }

    assert_redirected_to admin_order_path(@order)
    assert_equal "Permintaan pengembalian disetujui. Pelanggan diminta mengirim barang kembali.", flash[:notice]

    @return_request.reload
    assert @return_request.approved?
    assert_not_nil @return_request.ship_back_deadline
    assert_equal "Silakan kirim barangnya", @return_request.admin_note
    assert_equal "Pelanggan langganan", @return_request.internal_note
  end

  test "admin approves without a note" do
    patch approve_admin_return_request_path(@return_request)

    assert_redirected_to admin_order_path(@order)
    assert @return_request.reload.approved?
  end

  test "admin rejects with a note" do
    patch reject_admin_return_request_path(@return_request),
          params: { admin_note: "Foto tidak menunjukkan kerusakan", internal_note: "Curiga" }

    assert_redirected_to admin_order_path(@order)
    assert_equal "Permintaan pengembalian ditolak.", flash[:notice]

    @return_request.reload
    assert @return_request.rejected?
    assert_equal "Foto tidak menunjukkan kerusakan", @return_request.admin_note
    assert_equal "Curiga", @return_request.internal_note
  end

  test "rejecting without a note is refused with a message and changes nothing" do
    [ nil, "", "   " ].each do |note|
      patch reject_admin_return_request_path(@return_request), params: { admin_note: note }

      assert_redirected_to admin_order_path(@order)
      assert_match(/wajib diisi saat menolak/, flash[:alert])
      assert @return_request.reload.requested?, "note #{note.inspect} must not reject the request"
    end
  end

  test "approving twice: the second is refused and the ship-back deadline does not change" do
    patch approve_admin_return_request_path(@return_request)
    deadline = @return_request.reload.ship_back_deadline

    travel_to(1.day.from_now) { patch approve_admin_return_request_path(@return_request) }

    assert_redirected_to admin_order_path(@order)
    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert_equal deadline, @return_request.reload.ship_back_deadline
  end

  test "approving a request already canceled by the customer is refused" do
    @return_request.cancel

    patch approve_admin_return_request_path(@return_request)

    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert @return_request.reload.canceled?
  end

  test "rejecting an already approved request is refused" do
    @return_request.approve

    patch reject_admin_return_request_path(@return_request), params: { admin_note: "Berubah pikiran" }

    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert @return_request.reload.approved?
  end

  test "status parameter has no effect" do
    patch approve_admin_return_request_path(@return_request), params: { status: "accepted", resolved_at: Time.current.iso8601 }

    assert @return_request.reload.approved?
    assert_nil @return_request.resolved_at
  end

  test "admin decision creates no refund and changes neither stock nor order status" do
    assert_no_difference -> { Refund.count } do
      patch approve_admin_return_request_path(@return_request)
    end

    assert_equal 3, @product.reload.stock
    assert @order.reload.completed?
  end

  test "regular customer cannot approve or reject" do
    sign_out
    sign_in_as @user

    patch approve_admin_return_request_path(@return_request)
    assert_redirected_to root_path

    patch reject_admin_return_request_path(@return_request), params: { admin_note: "Coba-coba" }
    assert_redirected_to root_path

    assert @return_request.reload.requested?
    assert_nil @return_request.approved_at
    assert_nil @return_request.admin_note
  end

  test "without login, redirects to the login page" do
    sign_out

    patch approve_admin_return_request_path(@return_request)

    assert_redirected_to new_session_path
    assert @return_request.reload.requested?
  end

  test "nonexistent request yields 404" do
    patch approve_admin_return_request_path(id: 0)
    assert_response :not_found

    patch reject_admin_return_request_path(id: 0), params: { admin_note: "x" }
    assert_response :not_found
  end

  # ---- item inspection (stage 5) ----

  def ship_back_return
    @return_request.approve
    @return_request.ship_back(courier: "JNE", tracking_number: "JNE123456")
    @return_request.reload
  end

  test "admin marks the item as in good condition: stock increases and a refund is created" do
    ship_back_return

    assert_difference -> { Refund.count }, 1 do
      patch accept_admin_return_request_path(@return_request), params: { admin_note: "Barang layak", internal_note: "Kondisi mulus" }
    end

    assert_redirected_to admin_order_path(@order)
    assert_equal "Barang diterima dan layak. Refund dibuat dan stok dikembalikan.", flash[:notice]
    @return_request.reload
    assert @return_request.accepted?
    assert_equal "Barang layak", @return_request.admin_note
    assert_equal "Kondisi mulus", @return_request.internal_note
    assert_equal 4, @product.reload.stock
    assert_not_nil @return_request.refund
    assert @order.reload.completed?
  end

  test "accepting a gateway payment schedules SubmitRefundJob" do
    ship_back_return

    assert_enqueued_jobs 1, only: SubmitRefundJob do
      patch accept_admin_return_request_path(@return_request), params: { admin_note: "Barang layak" }
    end

    assert_enqueued_with(job: SubmitRefundJob, args: [ @return_request.reload.refund.id ])
  end

  test "accepting a manual payment does not schedule SubmitRefundJob" do
    @order.payments.confirmed.first.update_columns(channel: Payment.channels[:manual])
    ship_back_return

    assert_no_enqueued_jobs only: SubmitRefundJob do
      patch accept_admin_return_request_path(@return_request), params: { admin_note: "Barang layak" }
    end

    assert @return_request.reload.accepted?
  end

  test "admin marks the item as not in good condition without restocking or a refund" do
    ship_back_return

    assert_no_difference -> { Refund.count } do
      patch reject_item_admin_return_request_path(@return_request), params: { admin_note: "Layar retak karena jatuh" }
    end

    assert_redirected_to admin_order_path(@order)
    assert_equal "Barang diperiksa dan ditandai tidak layak.", flash[:notice]
    assert @return_request.reload.item_rejected?
    assert_equal 3, @product.reload.stock
  end

  test "admin marks the item as not received without restocking or a refund" do
    ship_back_return

    assert_no_difference -> { Refund.count } do
      patch not_received_admin_return_request_path(@return_request), params: { admin_note: "Paket tidak pernah tiba" }
    end

    assert_redirected_to admin_order_path(@order)
    assert_equal "Permintaan ditutup: barang tidak sampai.", flash[:notice]
    assert @return_request.reload.not_received?
    assert_nil @return_request.received_at
    assert_equal 3, @product.reload.stock
  end

  test "decision without a note is refused and changes nothing" do
    ship_back_return

    [ :accept_admin_return_request_path, :reject_item_admin_return_request_path, :not_received_admin_return_request_path ].each do |route|
      [ nil, "", "   " ].each do |note|
        assert_no_difference -> { Refund.count } do
          patch public_send(route, @return_request), params: { admin_note: note }
        end

        assert_redirected_to admin_order_path(@order)
        assert_match(/wajib diisi untuk keputusan pemeriksaan/, flash[:alert], "#{route} note #{note.inspect}")
        assert @return_request.reload.shipped_back?
        assert_equal 3, @product.reload.stock
      end
    end
  end

  test "accepting twice: the second is refused and stock increases only once" do
    ship_back_return
    patch accept_admin_return_request_path(@return_request), params: { admin_note: "Barang layak" }

    assert_no_difference -> { Refund.count } do
      patch accept_admin_return_request_path(@return_request), params: { admin_note: "Barang layak lagi" }
    end

    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert_equal 4, @product.reload.stock
  end

  test "decision on a request not yet shipped back is refused" do
    [ :requested, :approved ].each do |status|
      delete_return_requests
      return_request = create_return_request(@order)
      return_request.approve if status == :approved

      patch accept_admin_return_request_path(return_request), params: { admin_note: "Catatan" }
      assert_equal "Permintaan ini sudah diproses.", flash[:alert], "accept from #{status}"

      patch reject_item_admin_return_request_path(return_request), params: { admin_note: "Catatan" }
      patch not_received_admin_return_request_path(return_request), params: { admin_note: "Catatan" }

      assert_equal status.to_s, return_request.reload.status
      assert_equal 3, @product.reload.stock
    end
    assert_equal 0, Refund.count
  end

  test "regular customer cannot decide an inspection" do
    ship_back_return
    sign_out
    sign_in_as @user

    assert_no_difference -> { Refund.count } do
      patch accept_admin_return_request_path(@return_request), params: { admin_note: "Coba-coba" }
      assert_redirected_to root_path
      patch reject_item_admin_return_request_path(@return_request), params: { admin_note: "Coba-coba" }
      assert_redirected_to root_path
      patch not_received_admin_return_request_path(@return_request), params: { admin_note: "Coba-coba" }
      assert_redirected_to root_path
    end

    assert @return_request.reload.shipped_back?
    assert_equal 3, @product.reload.stock
  end

  test "inspection without login redirects to the login page" do
    ship_back_return
    sign_out

    patch accept_admin_return_request_path(@return_request), params: { admin_note: "Coba-coba" }

    assert_redirected_to new_session_path
    assert @return_request.reload.shipped_back?
  end

  test "inspecting a nonexistent request yields 404" do
    [ :accept_admin_return_request_path, :reject_item_admin_return_request_path, :not_received_admin_return_request_path ].each do |route|
      patch public_send(route, id: 0), params: { admin_note: "x" }
      assert_response :not_found, route.to_s
    end
  end

  test "status and refund_id parameters have no effect on the inspection" do
    ship_back_return

    patch reject_item_admin_return_request_path(@return_request),
          params: { admin_note: "Tidak layak", status: "accepted", refund_id: 999 }

    @return_request.reload
    assert @return_request.item_rejected?
    assert_nil @return_request.refund_id
  end

  def delete_return_requests
    ReturnRequest.where(order: @order).delete_all
  end

  # ---- return request list (stage 6, Task 2) ----

  # one request per status; @return_request (requested) already exists from setup
  def prepare_one_per_status
    requests_by_status = { "requested" => [ @order, @return_request ] }
    (ReturnRequest.statuses.keys - [ "requested" ]).each do |status|
      order = create_completed_order
      requests_by_status[status] = [ order, create_return_request(order, status: status.to_sym) ]
    end
    requests_by_status
  end

  def order_link(order) = admin_order_path(order)

  def order_link_present?(order)
    css_select("a[href='#{order_link(order)}']").any?
  end

  def row_statuses
    css_select("tbody .badge").map { |badge| badge.text.strip }
  end

  test "admin sees the list of all return requests" do
    requests_by_status = prepare_one_per_status

    get admin_return_requests_path

    assert_response :success
    assert_select "h1", text: /Permintaan Retur/
    requests_by_status.each do |status, (order, _)|
      assert order_link_present?(order), "request #{status} must be in the list"
    end
    assert_select "body", text: /Budi/
    assert_select "body", text: /Barang rusak/

    # every row has a "Lihat" link to its order page
    view_targets = css_select("a").select { |a| a.text.strip == "Lihat" }.map { |a| a["href"] }.sort
    assert_equal requests_by_status.values.map { |(order, _)| order_link(order) }.sort, view_targets
  end

  test "status filter shows only requests with that status" do
    requests_by_status = prepare_one_per_status

    requests_by_status.each_key do |status|
      get admin_return_requests_path(status: status)

      assert_response :success
      requests_by_status.each do |other_status, (order, _)|
        if other_status == status
          assert order_link_present?(order), "filter #{status} must include request #{other_status}"
        else
          assert_not order_link_present?(order), "filter #{status} must not include request #{other_status}"
        end
      end
    end
  end

  test "rows in the filter use the matching status badge" do
    prepare_one_per_status
    order = create_completed_order
    create_return_request(order, status: :approved) # two approved requests

    get admin_return_requests_path(status: "approved")

    assert_equal [ "Disetujui", "Disetujui" ], row_statuses
  end

  test "there are filter links for all statuses" do
    get admin_return_requests_path

    ReturnRequest.statuses.each_key do |status|
      assert css_select("a[href*='status=#{status}']").any?, "the #{status} filter link must be present"
    end
  end

  test "unknown filter is ignored and shows everything without error" do
    requests_by_status = prepare_one_per_status

    [ { status: "bogus" }, { status: [ "x" ] }, { status: { foo: "bar" } }, { status: "" } ].each do |param|
      get admin_return_requests_path(param)

      assert_response :success, "param #{param.inspect}"
      requests_by_status.each_value { |(order, _)| assert order_link_present?(order) }
    end
  end

  test "nonsensical page values do not cause an error" do
    [ "abc", "-5", "0", "99999" ].each do |page_value|
      get admin_return_requests_path(page: page_value)

      assert_response :success, "page=#{page_value}"
    end
  end

  test "newest first ordering" do
    old_order = create_completed_order
    create_return_request(old_order).update_columns(created_at: 3.days.ago)
    new_order = create_completed_order
    create_return_request(new_order)

    get admin_return_requests_path

    assert response.body.index(order_link(new_order)) < response.body.index(order_link(old_order)),
           "the newest request must appear before the older one"
  end

  test "pagination of 20 per page" do
    20.times { create_return_request(create_completed_order) } # plus @return_request: 21 in total

    get admin_return_requests_path
    page_1 = css_select("a[href^='/admin/orders/']").map { |a| a["href"] }.uniq.size

    get admin_return_requests_path(page: 2)
    page_2 = css_select("a[href^='/admin/orders/']").map { |a| a["href"] }.uniq.size

    assert_equal 20, page_1
    assert_equal 1, page_2
  end

  test "empty list shows a message" do
    delete_return_requests

    get admin_return_requests_path

    assert_response :success
    assert_match(/Belum ada permintaan retur\./, response.body)
  end

  test "internal note is not shown in the list" do
    @return_request.update_columns(internal_note: "RAHASIA-DAFTAR")

    get admin_return_requests_path

    assert_response :success
    assert_no_match(/RAHASIA-DAFTAR/, response.body)
  end

  test "regular customer is redirected away from the return list" do
    sign_out
    sign_in_as @user

    get admin_return_requests_path

    assert_redirected_to root_path
  end

  test "return list without login redirects to the login page" do
    sign_out

    get admin_return_requests_path

    assert_redirected_to new_session_path
  end

  # ---- sidebar ----

  def sidebar_return_link
    css_select("nav.admin-nav a").find { |a| a.text.include?("Retur") }
  end

  test "sidebar shows the Retur link with the number of requests awaiting action" do
    create_return_request(create_completed_order)                         # requested (2 including @return_request)
    create_return_request(create_completed_order, status: :shipped_back)  # awaiting admin
    create_return_request(create_completed_order, status: :approved)      # awaiting customer: not counted
    create_return_request(create_completed_order, status: :accepted)      # finished: not counted

    get admin_root_path

    link = sidebar_return_link
    assert_not_nil link, "the Retur link must be in the sidebar"
    assert_equal admin_return_requests_path, link["href"]
    assert_equal "3", link.at_css(".badge")&.text&.strip
  end

  test "without requests awaiting action, the badge is hidden but the link remains" do
    @return_request.update_columns(status: ReturnRequest.statuses[:accepted])

    get admin_root_path

    link = sidebar_return_link
    assert_not_nil link
    assert_nil link.at_css(".badge")
  end

  test "Retur link is active on the list page" do
    get admin_return_requests_path

    active_links = css_select("nav.admin-nav a.active").map { |a| a.text.strip }
    assert active_links.any? { |text| text.include?("Retur") }, "the Retur link must be active, currently active: #{active_links.inspect}"
  end
end
