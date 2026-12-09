require "test_helper"

# Task 5: what happens when SENDING an email fails.
#
# deliver_later enqueues ActionMailer::MailDeliveryJob; the worker then talks to the SMTP server.
# Two kinds of failure need different treatment:
#   - temporary (the mail server is down / slow): wait and try again   -> retry_on
#   - permanent (the order was deleted, there is nothing to send):     -> discard_on
#   - a bug in our code (e.g. NoMethodError): Active Job does NOT retry it; it goes straight to
#     Sidekiq, which retries a few times and then moves it to the Dead tab for a human to look at.
#
# To simulate a broken mail server we register a fake delivery method ("flaky") that raises
# a chosen error a chosen number of times, then delivers normally.
class OrderMailerDeliveryTest < ActionMailer::TestCase
  include ActiveJob::TestHelper

  # A fake SMTP server. Settings are class-level so the test can set them before the job runs.
  class FlakyDelivery
    class << self
      attr_accessor :attempts, :failures, :error
    end

    def initialize(_settings) = nil

    def deliver!(mail)
      self.class.attempts += 1
      raise self.class.error, "simulated SMTP failure" if self.class.attempts <= self.class.failures

      ActionMailer::Base.deliveries << mail
    end
  end
  ActionMailer::Base.add_delivery_method :flaky, FlakyDelivery

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @user, product: @product, status: :pending)

    FlakyDelivery.attempts = 0
    OrderMailer.delivery_method = :flaky
  end

  teardown do
    OrderMailer.delivery_method = :test
  end

  def mail_server_fails(times, with: Net::OpenTimeout)
    FlakyDelivery.failures = times
    FlakyDelivery.error = with
  end

  # Enqueue the email, then keep running the queue until it is empty: every failed attempt that
  # retry_on catches puts the NEXT attempt in the queue, so the whole retry story plays out here.
  # (We use perform_enqueued_jobs WITHOUT a block on purpose: the block form turns any error into a
  #  test failure, and we want to see the real error with assert_raises.)
  def send_order_created_email
    OrderMailer.order_created(@order).deliver_later
    10.times do # a safety limit, so a broken retry rule cannot loop forever
      break if enqueued_jobs.empty?
      perform_enqueued_jobs
    end
  end

  # --- temporary errors: retried ------------------------------------------------

  test "a timeout is retried and the email is sent once the server answers" do
    mail_server_fails 2, with: Net::OpenTimeout

    send_order_created_email

    assert_equal 3, FlakyDelivery.attempts            # fail, fail, success
    assert_equal 1, ActionMailer::Base.deliveries.size # exactly one email, not three
  end

  # Mailpit/SMTP server stopped: the TCP connection is refused. Also temporary.
  test "connection refused (mail server down) is retried" do
    mail_server_fails 1, with: Errno::ECONNREFUSED

    send_order_created_email

    assert_equal 2, FlakyDelivery.attempts
    assert_equal 1, ActionMailer::Base.deliveries.size
  end

  # retry_on has a limit (attempts: 5). After the 5th failure the error is raised again,
  # so Sidekiq sees it and shows it in the Retries tab (and later Dead).
  test "after 5 failed attempts Active Job gives up and raises the error" do
    mail_server_fails 99, with: Net::ReadTimeout

    assert_raises(Net::ReadTimeout) { send_order_created_email }
    assert_equal 5, FlakyDelivery.attempts
    assert_empty ActionMailer::Base.deliveries
  end

  # --- a bug: not retried by Active Job -------------------------------------------

  # Retrying a bug 5 times only produces 5 identical errors. Active Job lets it through at once.
  test "an unexpected error is not retried by Active Job" do
    mail_server_fails 99, with: RuntimeError

    assert_raises(RuntimeError) { send_order_created_email }
    assert_equal 1, FlakyDelivery.attempts
  end

  # --- permanent: discarded ---------------------------------------------------------

  # Review Focus 4 for emails: the order is gone before the worker runs the mail job.
  test "an email about a deleted order is discarded, not retried" do
    mail_server_fails 0
    OrderMailer.order_created(@order).deliver_later
    @order.destroy!

    assert_nothing_raised { perform_enqueued_jobs }
    assert_equal 0, FlakyDelivery.attempts
    assert_empty ActionMailer::Base.deliveries
  end

  # --- Sidekiq's own retry ----------------------------------------------------------

  # When Active Job finally raises, Sidekiq has its OWN retry on top (default: 25 times over ~3 weeks).
  # 5 Active Job attempts x 25 Sidekiq retries would be far too many emails attempts, so we keep
  # Sidekiq's retry small. The setting lives in config/initializers/sidekiq.rb.
  test "Sidekiq retries a failed job at most 3 times" do
    assert_equal 3, Sidekiq.default_job_options["retry"]
  end
end
