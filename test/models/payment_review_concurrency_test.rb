require "test_helper"

class PaymentReviewConcurrencyTest < ActiveJob::TestCase
  # Each review uses a separate database connection.
  self.use_transactional_tests = false

  setup do
    @buyer = User.create!(
      name: "Budi", email_address: "review-#{SecureRandom.hex(6)}@example.test", password: "password"
    )
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order = create_order(user: @buyer, product: @product, status: :pending)
    @payment = @order.payments.create!(
      channel: :manual, status: :submitted, amount: @order.total,
      sender_name: "Budi", sender_bank: "BCA", proof: uploaded_photo
    )
  end

  teardown do
    # This test does not run in a transaction, so the audit entry written by confirm!/reject! was really
    # committed. It would stay in the table and break the counts of other tests, so remove it here.
    AuditLog.where(auditable: @payment).delete_all if @payment
    @payment&.proof&.purge
    @order&.destroy!
    @buyer&.destroy!
    @product&.destroy!
  end

  test "simultaneous confirmation and rejection record only one decision" do
    ready = Queue.new
    start = Queue.new
    decisions = { confirm!: [], reject!: ["Bukti tidak sesuai"] }
    workers = decisions.to_h do |decision, args|
      worker = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          payment = Payment.find(@payment.id)
          ready.push(true)
          payment.public_send(decision, *args) if start.pop
        end
      end
      [decision, worker]
    end

    assert_enqueued_jobs 1, only: NotificationJob do
      begin
        2.times { assert ready.pop(timeout: 5), "Payment review worker did not become ready" }
        2.times { start.push(true) }
      ensure
        start.close
      end
      results = workers.transform_values(&:value)
      assert_includes [
        { confirm!: true, reject!: false },
        { confirm!: false, reject!: true }
      ], results
    end

    @payment.reload
    assert_not_nil @payment.reviewed_at
    if @payment.confirmed?
      assert @order.reload.paid?
      assert_nil @payment.note
      assert_enqueued_with(job: NotificationJob, args: ["payment_confirmed", @payment])
    else
      assert @payment.rejected?
      assert @order.reload.pending?
      assert_equal "Bukti tidak sesuai", @payment.note
      assert_enqueued_with(job: NotificationJob, args: ["payment_rejected", @payment])
    end
  end
end
