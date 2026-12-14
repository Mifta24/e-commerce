require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "downcases and strips email_address" do
    user = User.new(email_address: " DOWNCASED@EXAMPLE.COM ")
    assert_equal("downcased@example.com", user.email_address)
  end

  # ---- total_spent excludes refunded orders (returns stage 5, Task 3) ----

  def set_up_orders_with_refunds
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)

    @intact     = create_completed_order
    @requested  = create_completed_order.tap { |order| create_refund(order, status: :requested) }
    @succeeded  = create_completed_order.tap { |order| create_refund(order, status: :succeeded) }
    @failed     = create_completed_order.tap { |order| create_refund(order, status: :failed) }
    @pending    = create_order(user: @user, product: @product, status: :pending)
  end

  test "total_spent does not count refunded orders (requested and succeeded)" do
    set_up_orders_with_refunds

    customer = User.with_stats.find(@user.id)

    # intact (10,000) + failed (10,000); requested, succeeded, and pending are not counted
    assert_equal 20_000, customer.total_spent
  end

  test "total_spent still counts an order with a failed refund" do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    failed_order = create_completed_order
    create_refund(failed_order, status: :failed)

    assert_equal 10_000, User.with_stats.find(@user.id).total_spent
  end

  test "order_count still counts all orders, including refunded ones" do
    set_up_orders_with_refunds

    assert_equal 5, User.with_stats.find(@user.id).order_count
  end

  test "total_spent equals the sum of totals in Order.sold for that customer" do
    set_up_orders_with_refunds

    assert_equal Order.sold.where(user: @user).sum(:total), User.with_stats.find(@user.id).total_spent
  end

  test "a customer without orders still appears with total_spent and order_count of 0" do
    empty_user = User.create!(name: "Kosong", email_address: "kosong@example.com", password: "password")

    customer = User.with_stats.find(empty_user.id)

    assert_equal 0, customer.total_spent
    assert_equal 0, customer.order_count
  end

  test "another customer's refund does not affect total_spent" do
    set_up_orders_with_refunds
    other_user = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    other_order = create_completed_order(user: other_user)

    assert_equal 10_000, User.with_stats.find(other_user.id).total_spent
    assert_includes Order.sold, other_order
  end

  test "total_spent counts delivered orders" do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    create_delivered_order

    assert_equal 10_000, User.with_stats.find(@user.id).total_spent
  end

  test "purchased? is false for a delivered order" do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    create_delivered_order

    assert_not @user.purchased?(@product)
  end

  test "purchased? is true only for completed orders" do
    user    = User.create!(name: "Rina", email_address: "rina@example.com", password: "password")
    product = Product.create!(name: "Produk R", price: 10_000, stock: 3)

    order = create_order(user: user, product: product, status: :shipped)
    assert_not user.purchased?(product)

    order.update_columns(status: Order.statuses[:completed])
    assert user.purchased?(product)

    # owner's decision (2026-12-11): a returned order no longer counts as a purchase for rating
    order.update_columns(status: Order.statuses[:returned])
    assert_not user.purchased?(product)
  end

  # ---- muting (comment abuse controls) ----

  test "a new user is not muted" do
    user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    assert_not user.muted?
    assert_nil user.muted_at
  end

  test "mute! makes the user muted and records when" do
    user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    user.mute!
    assert user.reload.muted?
    assert_not_nil user.muted_at
  end

  test "unmute! lifts the mute" do
    user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    user.mute!
    user.unmute!
    assert_not user.reload.muted?
    assert_nil user.muted_at
  end
end
