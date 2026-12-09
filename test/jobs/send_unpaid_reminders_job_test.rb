require "test_helper"

# SendUnpaidRemindersJob runs every 15 minutes (config/schedule.yml). Each run reminds every order
# that is inside the reminder window and was not reminded yet (Order.needs_payment_reminder).
class SendUnpaidRemindersJobTest < ActiveJob::TestCase
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 50)
  end

  def unpaid_order(age:)
    create_order(user: @user, product: @product, status: :pending).tap do |order|
      order.update_columns(created_at: age.ago)
    end
  end

  def reminder_notifications
    enqueued_jobs.select { |job| job[:job] == NotificationJob && job[:args][0] == "unpaid_reminder" }
  end

  def reminder_emails
    enqueued_jobs.select { |job| job[:job] == ActionMailer::MailDeliveryJob && job[:args][1] == "unpaid_reminder" }
  end

  test "reminds the orders inside the window and leaves the others alone" do
    due   = unpaid_order(age: 23.hours)
    fresh = unpaid_order(age: 1.hour)
    late  = unpaid_order(age: 25.hours)

    SendUnpaidRemindersJob.perform_now

    assert_not_nil due.reload.reminded_at
    assert_nil fresh.reload.reminded_at
    assert_nil late.reload.reminded_at
    assert_equal 1, reminder_notifications.size
  end

  # Review Focus 5. The schedule runs the job every 15 minutes, so the same order is inside the
  # window for several runs. reminded_at makes sure it is reminded only the first time.
  test "running the job twice sends exactly one reminder per order" do
    unpaid_order(age: 23.hours)

    SendUnpaidRemindersJob.perform_now
    SendUnpaidRemindersJob.perform_now

    assert_equal 1, reminder_notifications.size
    assert_equal 1, reminder_emails.size
  end

  test "with nothing to remind, the job does nothing" do
    assert_no_enqueued_jobs { SendUnpaidRemindersJob.perform_now }
  end
end
