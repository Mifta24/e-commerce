require "test_helper"

class FakeGateway::ChargesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @charge = FakeGateway::Charge.create!(amount: 25_000, return_url: "http://www.example.com/orders/7")
  end

  test "charge page is shown without login with the amount, payment methods, and pay button" do
    get fake_gateway_charge_path(@charge.external_id)

    assert_response :success
    assert_select "body", text: /Rp25\.000/
    assert_select "body", text: /#{@charge.external_id}/
    assert_select "input[type=radio][name=payment_method]", count: 4
    assert_select "button", text: /Bayar Rp25\.000/
  end

  test "charge page uses the gateway layout, not the store navbar" do
    get fake_gateway_charge_path(@charge.external_id)

    assert_select "nav.site-nav", count: 0
    assert_select ".gw-card"
  end

  test "paid charge shows the result without a pay form" do
    @charge.pay!

    get fake_gateway_charge_path(@charge.external_id)

    assert_select ".gw-result", text: /Pembayaran berhasil/
    assert_select "button", text: /Bayar Rp/, count: 0
    assert_select "a[href=?]", "http://www.example.com/orders/7"
  end

  test "a return_url that points to another site is not followed" do
    charge = FakeGateway::Charge.create!(amount: 25_000, return_url: "https://evil.example/phish")

    patch fake_gateway_charge_path(charge.external_id)

    assert_redirected_to root_path
  end

  test "paying marks the charge as paid, schedules the callback, and returns to the store" do
    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ @charge.id, "payment.paid" ]) do
      patch fake_gateway_charge_path(@charge.external_id)
    end

    assert @charge.reload.paid?
    assert_redirected_to "http://www.example.com/orders/7"
  end

  test "paying twice does not schedule a second callback" do
    patch fake_gateway_charge_path(@charge.external_id)

    assert_no_enqueued_jobs do
      patch fake_gateway_charge_path(@charge.external_id)
    end
    assert_redirected_to "http://www.example.com/orders/7"
  end

  test "unknown charge yields 404" do
    get fake_gateway_charge_path("ch_nonexistent")

    assert_response :not_found
  end

  # ---- other outcomes and resend (stage 2) ----

  test "unpaid charge page offers pay, failed, and expired buttons" do
    get fake_gateway_charge_path(@charge.external_id)

    assert_select "button", text: /Bayar berhasil/
    assert_select "button", text: /Gagal/
    assert_select "button", text: /Kedaluwarsa/
  end

  test "outcome failed marks the charge as failed and schedules a payment.failed callback" do
    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ @charge.id, "payment.failed" ]) do
      patch fake_gateway_charge_path(@charge.external_id), params: { outcome: "failed" }
    end

    assert @charge.reload.failed?
    assert_redirected_to "http://www.example.com/orders/7"
  end

  test "outcome expired marks the charge as expired and schedules a payment.expired callback" do
    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ @charge.id, "payment.expired" ]) do
      patch fake_gateway_charge_path(@charge.external_id), params: { outcome: "expired" }
    end

    assert @charge.reload.expired?
  end

  test "unknown outcome changes nothing" do
    assert_no_enqueued_jobs do
      patch fake_gateway_charge_path(@charge.external_id), params: { outcome: "explode" }
    end

    assert @charge.reload.unpaid?
  end

  test "processed charge page offers resending the callback" do
    @charge.pay!

    get fake_gateway_charge_path(@charge.external_id)

    assert_select "button", text: /Kirim ulang callback/
  end

  test "resend schedules a callback of the requested type, even one that does not match the status (to test out-of-order delivery)" do
    @charge.pay!

    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ @charge.id, "payment.failed" ]) do
      post resend_fake_gateway_charge_path(@charge.external_id), params: { type: "payment.failed" }
    end

    assert_redirected_to fake_gateway_charge_path(@charge.external_id)
  end

  test "resend with an unknown type is rejected without scheduling anything" do
    assert_no_enqueued_jobs do
      post resend_fake_gateway_charge_path(@charge.external_id), params: { type: "payment.explode" }
    end

    assert_redirected_to fake_gateway_charge_path(@charge.external_id)
    assert flash[:alert].present?
  end

  # ---- refund simulation ----

  test "a new charge lets refunds succeed" do
    assert_not @charge.fail_refunds?
  end

  test "paid charge page offers the refund simulation; unpaid page does not" do
    get fake_gateway_charge_path(@charge.external_id)
    assert_select "button", text: /Refund gagal/, count: 0

    @charge.pay!
    get fake_gateway_charge_path(@charge.external_id)
    assert_select ".gw-tools", text: /Refund berikutnya: berhasil/
    assert_select "button", text: /Refund gagal/
    assert_select "button", text: /Refund berhasil/
  end

  test "refund_outcome failed makes later refunds fail, and succeeded switches back" do
    @charge.pay!

    patch refund_outcome_fake_gateway_charge_path(@charge.external_id), params: { refund_outcome: "failed" }
    assert @charge.reload.fail_refunds?
    assert_redirected_to fake_gateway_charge_path(@charge.external_id)
    follow_redirect!
    assert_select ".gw-tools", text: /Refund berikutnya: gagal/

    patch refund_outcome_fake_gateway_charge_path(@charge.external_id), params: { refund_outcome: "succeeded" }
    assert_not @charge.reload.fail_refunds?
  end

  test "unknown refund_outcome changes nothing" do
    @charge.pay!

    patch refund_outcome_fake_gateway_charge_path(@charge.external_id), params: { refund_outcome: "explode" }

    assert_not @charge.reload.fail_refunds?
    assert_redirected_to fake_gateway_charge_path(@charge.external_id)
    assert flash[:alert].present?
  end
end
