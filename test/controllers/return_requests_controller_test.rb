require "test_helper"

class ReturnRequestsControllerTest < ActionDispatch::IntegrationTest
  PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")

  setup do
    @user       = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other_user = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @product    = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order      = create_delivered_order
    sign_in_as @user
  end

  def photo(content: PNG, type: "image/png", name: "bukti.png")
    Rack::Test::UploadedFile.new(StringIO.new(content), type, original_filename: name)
  end

  def submit_request(order = @order, **attributes)
    params = { reason: "Barang rusak", description: "Layar pecah", photos: [ photo ] }.merge(attributes)
    post order_return_request_path(order), params: { return_request: params }
  end

  # ---- rate limit ----

  test "too many return requests are redirected back to the order with a warning" do
    # the test cache stores nothing; simulate a count that is already over the limit
    ReturnRequestsController.cache_store.define_singleton_method(:increment) { |*, **| 99 }

    assert_no_difference -> { ReturnRequest.count } do
      submit_request
    end

    assert_redirected_to order_path(@order)
    assert_match(/terlalu sering/, flash[:alert])
  ensure
    ReturnRequestsController.cache_store.singleton_class.remove_method(:increment)
  end

  # ---- form ----

  test "form is shown for an eligible order" do
    get new_order_return_request_path(@order)

    assert_response :success
    assert_select "form[action=?]", order_return_request_path(@order)
    ReturnRequest::REASONS.each { |reason| assert_select "option[value=?]", reason }
    assert_select "input[type=file][name=?]", "return_request[photos][]"
    assert_select "textarea[name=?]", "return_request[description]"
  end

  test "form is rejected for a completed order: completed is final" do
    completed_order = create_completed_order

    get new_order_return_request_path(completed_order)

    assert_redirected_to order_path(completed_order)
    assert_equal "Pengembalian hanya bisa diajukan setelah pesanan sampai.", flash[:alert]
  end

  test "form is rejected for an order that has not been delivered" do
    shipped_order = create_order(user: @user, product: @product, status: :shipped)

    get new_order_return_request_path(shipped_order)

    assert_redirected_to order_path(shipped_order)
    assert_equal "Pengembalian hanya bisa diajukan setelah pesanan sampai.", flash[:alert]
  end

  test "form is still shown for an order delivered long ago: there is no time window" do
    get new_order_return_request_path(create_delivered_order(delivered_at: 30.days.ago))

    assert_response :success
  end

  # ---- submitting ----

  test "customer submits a return with photos" do
    assert_difference -> { ReturnRequest.count }, 1 do
      submit_request
    end

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan pengembalian terkirim. Mohon tunggu persetujuan admin.", flash[:notice]

    return_request = ReturnRequest.last
    assert return_request.requested?
    assert_equal @user, return_request.user
    assert_equal @order, return_request.order
    assert_equal "Barang rusak", return_request.reason
    assert_equal "Layar pecah", return_request.description
    assert_equal 1, return_request.photos.count
  end

  test "can submit three photos at once" do
    assert_difference -> { ReturnRequest.count }, 1 do
      submit_request(photos: [ photo, photo(name: "b.png"), photo(name: "c.png") ])
    end

    assert_equal 3, ReturnRequest.last.photos.count
  end

  test "without photos shows an error and does not save" do
    assert_no_difference -> { ReturnRequest.count } do
      submit_request(photos: nil)
    end

    assert_response :unprocessable_entity
    assert_select "body", text: /minimal 1 foto/
    assert_select "form[action=?]", order_return_request_path(@order)
  end

  test "a non-image photo is rejected and not saved" do
    assert_no_difference -> { ReturnRequest.count } do
      submit_request(photos: [ photo(content: "%PDF-1.4", type: "application/pdf", name: "bukti.pdf") ])
    end

    assert_response :unprocessable_entity
    assert_select "body", text: /harus berformat JPG, PNG, atau WebP/
  end

  test "four photos are rejected and not saved" do
    assert_no_difference -> { ReturnRequest.count } do
      submit_request(photos: Array.new(4) { |i| photo(name: "f#{i}.png") })
    end

    assert_response :unprocessable_entity
    assert_select "body", text: /maksimal 3 foto/
  end

  test "blank reason is rejected, the form is shown again with the description preserved" do
    assert_no_difference -> { ReturnRequest.count } do
      submit_request(reason: "", description: "Layar pecah di sudut")
    end

    assert_response :unprocessable_entity
    assert_select "textarea", text: /Layar pecah di sudut/
  end

  test "reason Lainnya without a description is rejected" do
    assert_no_difference -> { ReturnRequest.count } do
      submit_request(reason: "Lainnya", description: "")
    end

    assert_response :unprocessable_entity
  end

  test "status and customer cannot be set through parameters" do
    submit_request(status: "accepted", user_id: @other_user.id, admin_note: "sudah disetujui", internal_note: "x")

    return_request = ReturnRequest.last
    assert return_request.requested?
    assert_equal @user, return_request.user
    assert_nil return_request.admin_note
    assert_nil return_request.internal_note
  end

  test "a manual submission for a completed order is rejected" do
    completed_order = create_completed_order

    assert_no_difference -> { ReturnRequest.count } do
      submit_request(completed_order)
    end

    assert_redirected_to order_path(completed_order)
    assert_equal "Pengembalian hanya bisa diajukan setelah pesanan sampai.", flash[:alert]
  end

  test "a manual submission for a shipped order is rejected" do
    shipped_order = create_order(user: @user, product: @product, status: :shipped)

    assert_no_difference -> { ReturnRequest.count } do
      submit_request(shipped_order)
    end

    assert_redirected_to order_path(shipped_order)
    assert_equal "Pengembalian hanya bisa diajukan setelah pesanan sampai.", flash[:alert]
  end

  test "submitting twice does not create two requests" do
    submit_request

    assert_no_difference -> { ReturnRequest.count } do
      submit_request
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini sudah punya permintaan pengembalian.", flash[:alert]
  end

  test "after the request is canceled, the customer may submit again" do
    create_return_request(@order, status: :canceled)

    assert_difference -> { ReturnRequest.count }, 1 do
      submit_request
    end

    assert_redirected_to order_path(@order)
  end

  # ---- security ----

  test "another user's order is not found" do
    other_order = create_delivered_order(user: @other_user)

    get new_order_return_request_path(other_order)
    assert_response :not_found

    assert_no_difference -> { ReturnRequest.count } do
      submit_request(other_order)
    end
    assert_response :not_found
  end

  test "without login, redirects to the login page" do
    sign_out

    get new_order_return_request_path(@order)
    assert_redirected_to new_session_path

    assert_no_difference -> { ReturnRequest.count } do
      submit_request
    end
    assert_redirected_to new_session_path
  end

  # ---- canceling the request (stage 3) ----

  test "customer cancels a requested request" do
    return_request = create_return_request(@order)

    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan pengembalian dibatalkan.", flash[:notice]
    assert return_request.reload.canceled?
    assert_not_nil return_request.resolved_at
  end

  test "customer cancels an already approved request" do
    return_request = create_return_request(@order)
    return_request.approve(admin_note: "Silakan kirim")

    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan pengembalian dibatalkan.", flash[:notice]
    assert return_request.reload.canceled?
  end

  test "an already rejected request cannot be canceled" do
    return_request = create_return_request(@order)
    return_request.reject(admin_note: "Foto tidak jelas")
    decided_at = return_request.reload.resolved_at

    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini tidak bisa dibatalkan.", flash[:alert]
    assert return_request.reload.rejected?
    assert_equal decided_at, return_request.resolved_at
  end

  test "canceling twice: the second is rejected without error" do
    create_return_request(@order)
    patch cancel_order_return_request_path(@order)

    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini tidak bisa dibatalkan.", flash[:alert]
  end

  test "order without a request: alert, not an error" do
    patch cancel_order_return_request_path(@order)

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini tidak bisa dibatalkan.", flash[:alert]
  end

  test "canceling the request of another user's order yields 404 and changes nothing" do
    other_order = create_delivered_order(user: @other_user)
    return_request = create_return_request(other_order)

    patch cancel_order_return_request_path(other_order)

    assert_response :not_found
    assert return_request.reload.requested?
  end

  test "canceling without login redirects to the login page" do
    return_request = create_return_request(@order)
    sign_out

    patch cancel_order_return_request_path(@order)

    assert_redirected_to new_session_path
    assert return_request.reload.requested?
  end

  test "after cancellation, the customer can submit again" do
    create_return_request(@order)
    patch cancel_order_return_request_path(@order)

    assert_difference -> { ReturnRequest.count }, 1 do
      submit_request
    end

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan pengembalian terkirim. Mohon tunggu persetujuan admin.", flash[:notice]
  end

  test "canceling the request creates no refund and changes neither stock nor the order" do
    create_return_request(@order)

    assert_no_difference -> { Refund.count } do
      patch cancel_order_return_request_path(@order)
    end

    assert_equal 3, @product.reload.stock
    assert @order.reload.delivered?
  end

  # ---- ship-back tracking number (stage 4) ----

  def submit_tracking(order = @order, courier: "JNE", tracking: "JNE123456")
    patch ship_back_order_return_request_path(order), params: { return_courier: courier, return_tracking_number: tracking }
  end

  def prepare_approved(order = @order)
    create_return_request(order).tap(&:approve)
  end

  test "customer enters the ship-back tracking number" do
    return_request = prepare_approved

    submit_tracking

    assert_redirected_to order_path(@order)
    assert_equal "Nomor resi tersimpan. Menunggu toko memeriksa barang.", flash[:notice]
    return_request.reload
    assert return_request.shipped_back?
    assert_equal "JNE", return_request.return_courier
    assert_equal "JNE123456", return_request.return_tracking_number
    assert_not_nil return_request.shipped_back_at
  end

  test "blank tracking number is rejected with a message" do
    return_request = prepare_approved

    submit_tracking(tracking: "   ")

    assert_redirected_to order_path(@order)
    assert_match(/wajib diisi/, flash[:alert])
    assert return_request.reload.approved?
  end

  test "courier outside the list is rejected" do
    return_request = prepare_approved

    submit_tracking(courier: "Kurir Gelap")

    assert_redirected_to order_path(@order)
    assert_match(/tidak valid/, flash[:alert])
    assert return_request.reload.approved?
  end

  test "tracking number after the deadline is rejected" do
    return_request = prepare_approved

    travel_to(return_request.reload.ship_back_deadline + 1.minute) { submit_tracking }

    assert_redirected_to order_path(@order)
    assert_equal "Batas pengiriman barang sudah lewat.", flash[:alert]
    assert return_request.reload.approved?
  end

  test "submitting the tracking number twice: the second is rejected without error and the tracking number is unchanged" do
    return_request = prepare_approved
    submit_tracking(tracking: "FIRST")

    submit_tracking(tracking: "SECOND")

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert_equal "FIRST", return_request.reload.return_tracking_number
  end

  test "a request that is not yet approved cannot receive a tracking number" do
    return_request = create_return_request(@order)

    submit_tracking

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini sudah diproses.", flash[:alert]
    assert return_request.reload.requested?
    assert_nil return_request.return_tracking_number
  end

  test "submitting a tracking number for an order without a request: alert, not an error" do
    submit_tracking

    assert_redirected_to order_path(@order)
    assert_equal "Permintaan ini tidak bisa diproses.", flash[:alert]
  end

  test "tracking number for another user's order yields 404 and changes nothing" do
    other_order = create_delivered_order(user: @other_user)
    return_request = prepare_approved(other_order)

    submit_tracking(other_order)

    assert_response :not_found
    assert return_request.reload.approved?
    assert_nil return_request.return_tracking_number
  end

  test "submitting a tracking number without login redirects to the login page" do
    return_request = prepare_approved
    sign_out

    submit_tracking

    assert_redirected_to new_session_path
    assert return_request.reload.approved?
  end

  test "other parameters cannot change the status or notes through tracking number submission" do
    return_request = prepare_approved

    patch ship_back_order_return_request_path(@order),
          params: { return_courier: "JNE", return_tracking_number: "RESI1", status: "accepted", admin_note: "disetujui", received_at: Time.current.iso8601 }

    return_request.reload
    assert return_request.shipped_back?
    assert_nil return_request.received_at
    assert_not_equal "disetujui", return_request.admin_note
  end
end
