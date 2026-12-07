require "test_helper"

class Admin::DashboardControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    sign_in_as @admin
  end

  # the first two summary figures on the dashboard: revenue (rupiah) and the number of paid orders
  def summary_figures
    css_select(".fs-4.fw-semibold").map { |el| el.text.strip }
  end

  test "dashboard revenue and order count exclude refunded orders" do
    create_completed_order
    refunded = create_completed_order
    refunded.update_columns(total: 70_000)
    create_refund(refunded)

    get admin_root_path

    assert_response :success
    revenue, order_count = summary_figures.first(2)
    assert_equal "Rp10.000", revenue
    assert_equal "1", order_count
  end

  test "order with a failed refund is still counted on the dashboard" do
    failed_refund_order = create_completed_order
    create_refund(failed_refund_order, status: :failed)

    get admin_root_path

    revenue, order_count = summary_figures.first(2)
    assert_equal "Rp10.000", revenue
    assert_equal "1", order_count
  end

  test "dashboard without orders shows zero" do
    get admin_root_path

    revenue, order_count = summary_figures.first(2)
    assert_equal "Rp0", revenue
    assert_equal "0", order_count
  end
end
