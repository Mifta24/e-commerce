require "test_helper"

class Admin::CustomersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    sign_in_as @admin

    create_completed_order
    create_completed_order.tap { |order| create_refund(order, status: :succeeded) }
  end

  test "customer list shows total spent excluding refunded orders" do
    get admin_customers_path

    assert_response :success
    row = css_select("tr").find { |tr| tr.text.include?("budi@example.com") }
    assert_not_nil row, "the customer row must be present"
    order_count, total = row.css("td.text-end").first(2).map { |td| td.text.strip }
    assert_equal "2", order_count, "the order count still counts all orders"
    assert_equal "Rp10.000", total
  end

  test "customer detail shows total spent excluding refunded orders" do
    get admin_customer_path(@user)

    assert_response :success
    total, order_count = css_select(".stat-card__value").first(2).map { |el| el.text.strip }
    assert_equal "Rp10.000", total
    assert_equal "2", order_count
  end

  test "sorting by spending uses the total that already excludes refunds" do
    middle = User.create!(name: "Menengah", email_address: "menengah@example.com", password: "password")
    small    = User.create!(name: "Kecil", email_address: "kecil@example.com", password: "password")
    create_completed_order(user: middle).update_columns(total: 100_000)
    create_completed_order(user: small).update_columns(total: 5_000)
    expensive = create_completed_order(user: @user)
    expensive.update_columns(total: 1_000_000)
    create_refund(expensive) # Rp1.000.000 has been refunded: it must not make Budi the top spender

    get admin_customers_path(sort: "spending")

    names = css_select("tbody tr td:first-child a").map { |a| a.text.strip }
    assert_equal [ "Menengah", "Budi", "Kecil" ], names.first(3)
  end

  # ---- unmute (comment abuse controls) ----

  test "customer detail shows Dibisukan and an unmute button only when muted" do
    get admin_customer_path(@user)
    assert_select "form[action=?]", unmute_admin_customer_path(@user), 0
    assert_not_includes response.body, "Dibisukan"

    @user.mute!
    get admin_customer_path(@user)
    assert_select "form[action=?]", unmute_admin_customer_path(@user), 1
    assert_includes response.body, "Dibisukan sejak #{@user.muted_at.strftime('%d-%m-%Y')}"
  end

  test "admin unmutes a customer" do
    @user.mute!
    patch unmute_admin_customer_path(@user)
    assert_not @user.reload.muted?
    assert_redirected_to admin_customer_path(@user)
    assert_equal "Bisu dibuka.", flash[:notice]
  end

  test "a regular customer cannot unmute" do
    @user.mute!
    sign_in_as @user
    patch unmute_admin_customer_path(@user)
    assert @user.reload.muted?
    assert_redirected_to root_url
  end
end
