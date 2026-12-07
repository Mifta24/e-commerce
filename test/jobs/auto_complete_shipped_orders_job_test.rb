require "test_helper"

class AutoCompleteShippedOrdersJobTest < ActiveJob::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
  end

  def create_shipped_order(shipped_at:)
    create_order(user: @user, product: @product, status: :shipped).tap do |order|
      order.update!(courier: "JNE", tracking_number: "JNE123", shipped_at: shipped_at)
    end
  end

  test "orders past the ship deadline are completed and the completion time is recorded" do
    overdue = create_shipped_order(shipped_at: 8.days.ago)

    AutoCompleteShippedOrdersJob.perform_now

    assert overdue.reload.completed?
    assert_in_delta Time.current, overdue.completed_at, 5.seconds
  end

  test "orders not yet past the deadline are unchanged" do
    not_overdue = create_shipped_order(shipped_at: 6.days.ago)

    AutoCompleteShippedOrdersJob.perform_now

    assert not_overdue.reload.shipped?
    assert_nil not_overdue.completed_at
  end

  test "one invalid order does not stop the other orders" do
    broken = create_shipped_order(shipped_at: 9.days.ago)
    broken.update_columns(recipient_name: "") # makes update! fail
    healthy = create_shipped_order(shipped_at: 8.days.ago)

    assert_nothing_raised { AutoCompleteShippedOrdersJob.perform_now }

    assert broken.reload.shipped?
    assert healthy.reload.completed?
  end

  test "running the job twice does not change completed_at of a completed order" do
    overdue = create_shipped_order(shipped_at: 8.days.ago)
    AutoCompleteShippedOrdersJob.perform_now
    first_time = overdue.reload.completed_at

    AutoCompleteShippedOrdersJob.perform_now

    assert_equal first_time, overdue.reload.completed_at
  end

  test "an order already received by the customer is not touched by the job" do
    overdue = create_shipped_order(shipped_at: 8.days.ago)
    overdue.receive
    received_at = overdue.reload.completed_at

    AutoCompleteShippedOrdersJob.perform_now

    assert_equal received_at, overdue.reload.completed_at
  end

  test "the job runs on the default queue" do
    assert_equal "default", AutoCompleteShippedOrdersJob.new.queue_name
  end
end
