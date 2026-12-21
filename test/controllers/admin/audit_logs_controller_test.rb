require "test_helper"

class Admin::AuditLogsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin   = User.create!(name: "Admin Rina", email_address: "admin@example.com", password: "password", role: :admin)
    @buyer   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @buyer, product: @product, status: :pending)
    @payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_x")
  end

  def log!(action, details = {}, as: nil)
    Current.session = as&.sessions&.create!
    AuditLog.record!(action, @payment, details)
  ensure
    Current.reset
  end

  test "an admin sees who did what, in the newest-first order" do
    log!("payment.confirmed", { "amount" => 10_000, "order_id" => @order.id }, as: @admin)
    log!("payment.settled", { "amount" => 10_000, "order_id" => @order.id, "source" => "gateway" })
    sign_in_as @admin

    get admin_audit_logs_path

    assert_response :success
    assert_select "tbody tr", 2
    assert_select "tbody tr:first-child", text: /Sistem/
    assert_select "tbody tr:first-child", text: /Pembayaran lunas/
    assert_select "tbody tr:last-child", text: /Admin Rina/
    assert_select "tbody tr:last-child", text: /Pembayaran dikonfirmasi/
    assert_select "tbody tr:last-child", text: /Rp10\.000/
    assert_select "tbody tr:last-child a[href=?]", admin_order_path(@order)
  end

  test "order and refund entries are shown with their facts and a link to the order" do
    Current.session = @admin.sessions.create!
    shipped = create_order(user: @buyer, product: @product, status: :paid)
    shipped.ship(courier: "JNE", tracking_number: "JNE123")
    Current.reset
    sign_in_as @admin

    get admin_audit_logs_path

    assert_response :success
    assert_select "tbody tr", text: /Pesanan dikirim/
    assert_select "tbody tr", text: /Kurir: JNE/
    assert_select "tbody tr", text: /Resi: JNE123/
    assert_select "tbody tr a[href=?]", admin_order_path(shipped), text: "Pesanan ##{shipped.id}"
    assert_select "tbody tr", text: /Order #/, count: 0 # for an order the link is enough, no "Order #12 · Pesanan #12"
  end

  test "the reason typed by an admin is shown as text, never as HTML" do
    log!("payment.rejected", { "reason" => "<script>alert(1)</script>" }, as: @admin)
    sign_in_as @admin

    get admin_audit_logs_path

    assert_select "tbody script", 0
    assert_select "tbody tr", text: /<script>alert\(1\)<\/script>/
  end

  test "the list can be filtered by action, and an unknown filter is ignored" do
    log!("payment.confirmed", {}, as: @admin)
    log!("payment.rejected", { "reason" => "Buram" }, as: @admin)
    sign_in_as @admin

    get admin_audit_logs_path, params: { aksi: "payment.rejected" }
    assert_select "tbody tr", 1
    assert_select "tbody tr", text: /Buram/

    get admin_audit_logs_path, params: { aksi: "'; DROP TABLE audit_logs; --" }
    assert_response :success
    assert_select "tbody tr", 2
  end

  test "the list is paged" do
    26.times { log!("payment.confirmed", {}, as: @admin) }
    sign_in_as @admin

    get admin_audit_logs_path
    assert_select "tbody tr", 25

    get admin_audit_logs_path, params: { page: 2 }
    assert_select "tbody tr", 1
  end

  test "an empty log shows a friendly message" do
    sign_in_as @admin

    get admin_audit_logs_path

    assert_response :success
    assert_select "p", text: /Belum ada catatan/
  end

  test "a buyer is sent away" do
    log!("payment.confirmed", {}, as: @admin)
    sign_in_as @buyer

    get admin_audit_logs_path

    assert_redirected_to root_path
  end

  test "a visitor who is not logged in is sent to the login page" do
    get admin_audit_logs_path

    assert_redirected_to new_session_path
  end

  test "there is no way to change or delete an entry through the web" do
    %i[post patch put delete].each do |verb|
      assert_raises(ActionController::RoutingError, "#{verb} should not be routable") do
        Rails.application.routes.recognize_path("/admin/audit_logs/1", method: verb)
      end
    end
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path("/admin/audit_logs", method: :post)
    end
  end
end
