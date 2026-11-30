require "test_helper"

class FakeGateway::ChargesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @charge = FakeGateway::Charge.create!(amount: 25_000, return_url: "http://www.example.com/orders/7")
  end

  test "halaman tagihan tampil tanpa login dan menampilkan jumlah serta tombol bayar" do
    get fake_gateway_charge_path(@charge.external_id)

    assert_response :success
    assert_select "body", text: /Rp25\.000/
    assert_select "button, input[type=submit]", text: /Bayar berhasil/
  end

  test "membayar menandai tagihan paid, menjadwalkan callback, dan kembali ke toko" do
    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ @charge.id, "payment.paid" ]) do
      patch fake_gateway_charge_path(@charge.external_id)
    end

    assert @charge.reload.paid?
    assert_redirected_to "http://www.example.com/orders/7"
  end

  test "membayar dua kali tidak menjadwalkan callback kedua" do
    patch fake_gateway_charge_path(@charge.external_id)

    assert_no_enqueued_jobs do
      patch fake_gateway_charge_path(@charge.external_id)
    end
    assert_redirected_to "http://www.example.com/orders/7"
  end

  test "tagihan yang tidak dikenal menghasilkan 404" do
    get fake_gateway_charge_path("ch_tidakada")

    assert_response :not_found
  end
end
