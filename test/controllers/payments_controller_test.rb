require "test_helper"

class PaymentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order = create_order(user: @buyer, product: @product, status: :pending)
  end

  test "the buyer can submit proof one second before the payment deadline" do
    sign_in_as @buyer

    assert_difference -> { @order.payments.count }, 1 do
      travel_to(@order.payment_deadline - 1.second, with_usec: true) { submit_proof }
    end

    payment = @order.payments.sole
    assert payment.manual?
    assert payment.submitted?
    assert payment.proof.attached?
    assert_equal @order.total, payment.amount
    assert_redirected_to order_path(@order)
  end

  test "too many proof submissions are redirected back to the order with a warning" do
    sign_in_as @buyer
    # the test cache stores nothing; simulate a count that is already over the limit
    PaymentsController.cache_store.define_singleton_method(:increment) { |*, **| 99 }

    assert_no_difference -> { Payment.count } do
      submit_proof
    end

    assert_redirected_to order_path(@order)
    assert_match(/terlalu sering/, flash[:alert])
  ensure
    PaymentsController.cache_store.singleton_class.remove_method(:increment)
  end

  test "the buyer cannot submit proof at the payment deadline" do
    assert_proof_rejected_at(@order.payment_deadline)
  end

  test "the buyer cannot submit proof after the payment deadline" do
    assert_proof_rejected_at(@order.payment_deadline + 1.second)
  end

  test "proof is rejected when the order expires before the payment is saved" do
    sign_in_as @buyer
    deadline = @order.payment_deadline
    check_image = ImageUploadCheck.method(:error_for)
    expire_order = -> { travel_to(deadline + 1.second) { ExpireUnpaidOrdersJob.perform_now } }

    # Finish the expiration job between image validation and the locked save.
    ImageUploadCheck.define_singleton_method(:error_for) do |upload|
      result = check_image.call(upload)
      expire_order.call
      result
    end

    assert_no_difference ["Payment.count", "ActiveStorage::Attachment.count", "ActiveStorage::Blob.count"] do
      submit_proof
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak sedang menunggu pembayaran.", flash[:alert]
    assert @order.reload.canceled?
  ensure
    ImageUploadCheck.define_singleton_method(:error_for, check_image) if check_image
  end

  test "the expiration job preserves proof already awaiting verification" do
    sign_in_as @buyer
    submit_proof
    payment = @order.payments.sole

    travel_to(@order.payment_deadline + 1.second) { ExpireUnpaidOrdersJob.perform_now }

    assert @order.reload.pending?
    assert payment.reload.submitted?
    assert payment.proof.attached?
  end

  test "another buyer cannot submit proof for the order" do
    other_buyer = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    sign_in_as other_buyer

    assert_no_difference ["Payment.count", "ActiveStorage::Attachment.count", "ActiveStorage::Blob.count"] do
      submit_proof
    end

    assert_response :not_found
  end

  test "the buyer cannot submit proof for an already paid order" do
    @order.update!(status: :paid)
    sign_in_as @buyer

    assert_no_difference ["Payment.count", "ActiveStorage::Attachment.count", "ActiveStorage::Blob.count"] do
      submit_proof
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak sedang menunggu pembayaran.", flash[:alert]
  end

  test "the buyer cannot submit another proof while the first awaits verification" do
    sign_in_as @buyer
    submit_proof

    payment = @order.payments.sole
    assert_no_difference ["Payment.count", "ActiveStorage::Attachment.count", "ActiveStorage::Blob.count"] do
      submit_proof
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak sedang menunggu pembayaran.", flash[:alert]
    assert payment.reload.submitted?
  end

  test "the buyer cannot switch to manual proof while an online payment is waiting" do
    payment = @order.payments.create!(channel: :gateway, status: :waiting, amount: @order.total)
    sign_in_as @buyer

    assert_no_difference ["Payment.count", "ActiveStorage::Attachment.count", "ActiveStorage::Blob.count"] do
      submit_proof
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak sedang menunggu pembayaran.", flash[:alert]
    assert payment.reload.waiting?
  end

  private

  def assert_proof_rejected_at(time)
    sign_in_as @buyer

    assert_no_difference ["Payment.count", "ActiveStorage::Attachment.count", "ActiveStorage::Blob.count"] do
      travel_to(time, with_usec: true) { submit_proof }
    end

    assert_redirected_to order_path(@order)
    assert_equal "Pesanan ini tidak sedang menunggu pembayaran.", flash[:alert]
    assert @order.reload.pending?
  end

  def submit_proof
    post order_payments_path(@order),
         params: { payment: { sender_name: "Budi", sender_bank: "BCA", proof: uploaded_photo } }
  end
end
