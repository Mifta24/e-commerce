require "test_helper"

# Creating, renaming and deleting a category leaves an audit entry, written in the same transaction as the change.
# Deleting matters most: the products of that category silently lose it, so the entry says how many.
class Admin::CategoriesAuditTest < ActionDispatch::IntegrationTest
  setup do
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @category = Category.create!(name: "Sepatu")
    sign_in_as @admin
  end

  def logs(action) = AuditLog.where(action: action)

  def fail_audit_writes
    original = AuditLog.method(:record!)
    AuditLog.define_singleton_method(:record!) { |*, **| raise ActiveRecord::RecordInvalid }
    yield
  ensure
    AuditLog.define_singleton_method(:record!, original)
  end

  test "creating a category is audited" do
    assert_difference -> { logs("category.created").count }, 1 do
      post admin_categories_path, params: { category: { name: "Tas" } }
    end

    log = logs("category.created").sole
    assert_equal Category.find_by!(name: "Tas"), log.auditable
    assert_equal @admin, log.actor
    assert_equal({ "name" => [ nil, "Tas" ] }, log.details["changes"])
    assert_equal "127.0.0.1", log.ip_address
  end

  test "a category that fails validation leaves no audit entry" do
    assert_no_difference -> { AuditLog.count } do
      post admin_categories_path, params: { category: { name: "" } }
      post admin_categories_path, params: { category: { name: "Sepatu" } }   # duplicate
    end
  end

  test "renaming a category is audited with the old and new name" do
    assert_difference -> { logs("category.updated").count }, 1 do
      patch admin_category_path(@category), params: { category: { name: "Sepatu Lari" } }
    end

    log = logs("category.updated").sole
    assert_equal @category, log.auditable
    assert_equal @admin, log.actor
    assert_equal({ "name" => [ "Sepatu", "Sepatu Lari" ] }, log.details["changes"])
  end

  test "saving a category without changing anything leaves no audit entry" do
    assert_no_difference -> { AuditLog.count } do
      patch admin_category_path(@category), params: { category: { name: "Sepatu" } }
    end
  end

  test "a rename that fails validation leaves no audit entry" do
    assert_no_difference -> { AuditLog.count } do
      patch admin_category_path(@category), params: { category: { name: "" } }
    end
  end

  test "deleting a category is audited, with its name and how many products lost it" do
    2.times { |i| Product.create!(name: "Produk #{i}", price: 1000, stock: 1, category: @category) }

    assert_difference -> { logs("category.deleted").count }, 1 do
      delete admin_category_path(@category)
    end

    log = logs("category.deleted").sole
    assert_equal "Category", log.auditable_type
    assert_equal @category.id, log.auditable_id        # the record is gone; the entry still points to its id
    assert_equal @admin, log.actor
    assert_equal({ "name" => [ "Sepatu", nil ] }, log.details["changes"])
    assert_equal 2, log.details["products"]
  end

  test "a category stays when its audit entry cannot be written" do
    fail_audit_writes { delete admin_category_path(@category) }

    assert_response :unprocessable_content
    assert Category.exists?(@category.id)
  end

  test "a new category is not saved when its audit entry cannot be written" do
    assert_no_difference -> { Category.count } do
      fail_audit_writes { post admin_categories_path, params: { category: { name: "Tas" } } }
    end
    assert_response :unprocessable_content
  end

  test "a rename is not saved when its audit entry cannot be written" do
    fail_audit_writes { patch admin_category_path(@category), params: { category: { name: "Sepatu Lari" } } }

    assert_response :unprocessable_content
    assert_equal "Sepatu", @category.reload.name
  end
end
