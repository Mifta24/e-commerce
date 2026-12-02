require "test_helper"

class FakeGateway::ChargesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @charge = FakeGateway::Charge.create!(amount: 25_000, return_url: "http://www.example.com/orders/7")
  end

  test "halaman tagihan tampil tanpa login dengan jumlah, metode pembayaran, dan tombol bayar" do
    get fake_gateway_charge_path(@charge.external_id)

    assert_response :success
    assert_select "body", text: /Rp25\.000/
    assert_select "body", text: /#{@charge.external_id}/
    assert_select "input[type=radio][name=payment_method]", count: 4
    assert_select "button", text: /Bayar Rp25\.000/
  end

  test "halaman tagihan memakai layout gateway, bukan navbar toko" do
    get fake_gateway_charge_path(@charge.external_id)

    assert_select "nav.site-nav", count: 0
    assert_select ".gw-card"
  end

  test "tagihan yang sudah dibayar menampilkan hasil tanpa form bayar" do
    @charge.pay!

    get fake_gateway_charge_path(@charge.external_id)

    assert_select ".gw-result", text: /Pembayaran berhasil/
    assert_select "button", text: /Bayar Rp/, count: 0
    assert_select "a[href=?]", "http://www.example.com/orders/7"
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

  # ---- hasil lain dan kirim ulang (tahap 2) ----

  test "halaman tagihan unpaid menawarkan tombol bayar, gagal, dan kedaluwarsa" do
    get fake_gateway_charge_path(@charge.external_id)

    assert_select "button", text: /Bayar berhasil/
    assert_select "button", text: /Gagal/
    assert_select "button", text: /Kedaluwarsa/
  end

  test "outcome failed menandai tagihan failed dan menjadwalkan callback payment.failed" do
    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ @charge.id, "payment.failed" ]) do
      patch fake_gateway_charge_path(@charge.external_id), params: { outcome: "failed" }
    end

    assert @charge.reload.failed?
    assert_redirected_to "http://www.example.com/orders/7"
  end

  test "outcome expired menandai tagihan expired dan menjadwalkan callback payment.expired" do
    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ @charge.id, "payment.expired" ]) do
      patch fake_gateway_charge_path(@charge.external_id), params: { outcome: "expired" }
    end

    assert @charge.reload.expired?
  end

  test "outcome yang tidak dikenal tidak mengubah apa pun" do
    assert_no_enqueued_jobs do
      patch fake_gateway_charge_path(@charge.external_id), params: { outcome: "meledak" }
    end

    assert @charge.reload.unpaid?
  end

  test "halaman tagihan yang sudah diproses menawarkan kirim ulang callback" do
    @charge.pay!

    get fake_gateway_charge_path(@charge.external_id)

    assert_select "button", text: /Kirim ulang callback/
  end

  test "resend menjadwalkan callback dengan tipe yang diminta, termasuk yang tidak sesuai status (untuk uji tidak berurutan)" do
    @charge.pay!

    assert_enqueued_with(job: FakeGateway::DeliverWebhookJob, args: [ @charge.id, "payment.failed" ]) do
      post resend_fake_gateway_charge_path(@charge.external_id), params: { type: "payment.failed" }
    end

    assert_redirected_to fake_gateway_charge_path(@charge.external_id)
  end

  test "resend dengan tipe yang tidak dikenal ditolak tanpa menjadwalkan apa pun" do
    assert_no_enqueued_jobs do
      post resend_fake_gateway_charge_path(@charge.external_id), params: { type: "payment.meledak" }
    end

    assert_redirected_to fake_gateway_charge_path(@charge.external_id)
    assert flash[:alert].present?
  end
end
