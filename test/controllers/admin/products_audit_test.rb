require "test_helper"

# A price or stock change made by an admin must leave a trace: who, what, from which value to which.
# Stock also changes by itself (checkout, cancel, return). Those are NOT logged here: each already has its own
# entry through the order, and logging them as "product updated" would drown the admin's own edits.
class Admin::ProductsAuditTest < ActionDispatch::IntegrationTest
  setup do
    @admin    = User.create!(name: "Admin Rina", email_address: "admin@example.com", password: "password", role: :admin)
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product  = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    sign_in_as @admin
  end

  def last_log(action) = AuditLog.where(action: action).order(:id).last

  # --- create -------------------------------------------------------------------------------------

  test "creating a product writes product.created with its starting price and stock" do
    assert_difference -> { AuditLog.where(action: "product.created").count }, 1 do
      post admin_products_path, params: { product: { name: "Topi", price: 25_000, stock: 7 } }
    end

    log = last_log("product.created")
    created = Product.find_by!(name: "Topi")
    assert_equal @admin, log.actor
    assert_equal created, log.auditable
    assert_equal "Topi", log.details["name"]
    assert_equal({ "name" => [ nil, "Topi" ], "price" => [ nil, 25_000 ], "stock" => [ nil, 7 ] }, log.details["changes"])
  end

  test "a product that fails validation writes nothing" do
    assert_no_difference -> { AuditLog.count } do
      post admin_products_path, params: { product: { name: "", price: 1000, stock: 1 } }
    end
  end

  # --- update -------------------------------------------------------------------------------------

  test "changing price and stock writes product.updated with the old and new values" do
    assert_difference -> { AuditLog.where(action: "product.updated").count }, 1 do
      patch admin_product_path(@product), params: { product: { price: 95_000, stock: 10 } }
    end

    log = last_log("product.updated")
    assert_equal @admin, log.actor
    assert_equal @product, log.auditable
    assert_equal "Sneakers", log.details["name"]
    assert_equal({ "price" => [ 80_000, 95_000 ], "stock" => [ 3, 10 ] }, log.details["changes"])
  end

  test "only the fields that really changed are recorded" do
    patch admin_product_path(@product), params: { product: { price: 80_000, stock: 9 } } # same price, new stock

    assert_equal({ "stock" => [ 3, 9 ] }, last_log("product.updated").details["changes"])
  end

  test "an edit that changes nothing we watch (only the description) writes nothing" do
    assert_no_difference -> { AuditLog.count } do
      patch admin_product_path(@product), params: { product: { description: "Sepatu lari ringan" } }
    end
    assert_equal "Sepatu lari ringan", @product.reload.description
  end

  test "an invalid edit writes nothing and changes nothing" do
    assert_no_difference -> { AuditLog.count } do
      patch admin_product_path(@product), params: { product: { price: -1 } }
    end
    assert_equal 80_000, @product.reload.price
  end

  # --- destroy ------------------------------------------------------------------------------------

  test "deleting a product writes product.deleted, and the entry survives the product" do
    assert_difference -> { Product.count }, -1 do
      delete admin_product_path(@product)
    end

    log = last_log("product.deleted")
    assert_equal @admin, log.actor
    assert_equal "Product", log.auditable_type
    assert_equal @product.id, log.auditable_id
    assert_equal "Sneakers", log.details["name"], "the name is kept in the entry, because the product is gone"
    assert_nil log.auditable, "the product itself no longer exists"
  end

  test "a product that cannot be deleted (it was ordered) writes nothing" do
    create_order(user: @customer, product: @product, status: :paid)

    assert_no_difference [ "Product.count", "AuditLog.count" ] do
      delete admin_product_path(@product)
    end
  end

  # --- what is deliberately NOT logged ------------------------------------------------------------

  test "stock that moves by itself (a cancelled order gives it back) is not logged as a product change" do
    order = create_order(user: @customer, product: @product, status: :paid)

    assert_no_difference -> { AuditLog.where("action LIKE 'product.%'").count } do
      assert_changes -> { @product.reload.stock } do
        order.cancel
      end
    end
  end

  # --- no change without a log --------------------------------------------------------------------

  test "if the log cannot be written, the price change is rolled back" do
    original = AuditLog.method(:record!)
    AuditLog.define_singleton_method(:record!) { |*| raise "disk full" }

    assert_raises(RuntimeError) do
      patch admin_product_path(@product), params: { product: { price: 1 } }
    end

    assert_equal 80_000, @product.reload.price
  ensure
    AuditLog.define_singleton_method(:record!, original)
  end

  # --- the page -----------------------------------------------------------------------------------

  test "the audit page shows the old and new value" do
    patch admin_product_path(@product), params: { product: { price: 95_000, stock: 10 } }

    get admin_audit_logs_path

    assert_select "tbody tr", text: /Produk diubah/
    assert_select "tbody tr", text: /Harga: Rp80\.000 → Rp95\.000/
    assert_select "tbody tr", text: /Stok: 3 → 10/
    assert_select "tbody tr", text: /Produk: Sneakers/
  end
end
