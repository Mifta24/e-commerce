require "test_helper"

class ExpireReturnRequestsJobTest < ActiveJob::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
  end

  # approved request whose ship-back deadline is `deadline` from now
  def create_approved(deadline:)
    order = create_completed_order
    return_request = create_return_request(order)
    return_request.approve
    return_request.update_columns(ship_back_deadline: deadline)
    [ order, return_request ]
  end

  test "a request past the deadline becomes expired and resolved_at is set" do
    _, return_request = create_approved(deadline: 1.hour.ago)

    ExpireReturnRequestsJob.perform_now

    return_request.reload
    assert return_request.expired?
    assert_in_delta Time.current, return_request.resolved_at, 5.seconds
  end

  test "a request not yet past the deadline is unchanged" do
    _, return_request = create_approved(deadline: 1.hour.from_now)

    ExpireReturnRequestsJob.perform_now

    assert return_request.reload.approved?
    assert_nil return_request.resolved_at
  end

  test "a shipped_back request whose deadline has passed is not touched" do
    order, return_request = create_approved(deadline: 1.hour.from_now)
    return_request.ship_back(courier: "JNE", tracking_number: "RESI1")
    return_request.update_columns(ship_back_deadline: 1.day.ago)

    ExpireReturnRequestsJob.perform_now

    assert return_request.reload.shipped_back?
    assert_equal "RESI1", return_request.return_tracking_number
  end

  test "one request that fails to process does not stop the others" do
    _, broken = create_approved(deadline: 2.hours.ago)
    broken.photos.purge # update! will fail the "at least 1 photo" validation
    _, healthy = create_approved(deadline: 1.hour.ago)

    assert_nothing_raised { ExpireReturnRequestsJob.perform_now }

    assert broken.reload.approved?
    assert healthy.reload.expired?
  end

  test "running the job twice does not change resolved_at" do
    _, return_request = create_approved(deadline: 1.hour.ago)
    ExpireReturnRequestsJob.perform_now
    first_time = return_request.reload.resolved_at

    travel_to(2.hours.from_now) { ExpireReturnRequestsJob.perform_now }

    assert_equal first_time, return_request.reload.resolved_at
  end

  test "the job creates no refund and changes neither stock nor order status" do
    order, _ = create_approved(deadline: 1.hour.ago)

    assert_no_difference -> { Refund.count } do
      ExpireReturnRequestsJob.perform_now
    end

    assert_equal 3, @product.reload.stock
    assert order.reload.completed?
  end

  test "the job runs on the default queue" do
    assert_equal "default", ExpireReturnRequestsJob.new.queue_name
  end
end
