# The "pay" page of the fake gateway. In the real world this page belongs to Midtrans/Xendit,
# so it is deliberately open without login: the customer arrives here from the store, not as a store user.
class FakeGateway::ChargesController < ApplicationController
  allow_unauthenticated_access

  # This page belongs to the "payment provider": it looks separate from the store (no store navbar/footer).
  layout "gateway"

  # The outcomes the test page can simulate: what happens to the charge, and which callback the store gets.
  OUTCOMES = {
    "paid"    => { change: :pay!,    callback: "payment.paid",    notice: "Pembayaran tiruan berhasil. Gateway sedang mengabari toko." },
    "failed"  => { change: :fail!,   callback: "payment.failed",  notice: "Pembayaran tiruan gagal. Gateway sedang mengabari toko." },
    "expired" => { change: :expire!, callback: "payment.expired", notice: "Tagihan tiruan kedaluwarsa. Gateway sedang mengabari toko." }
  }.freeze

  # Callbacks that may be sent again by hand, to test duplicate and out-of-order delivery.
  RESENDABLE_TYPES = OUTCOMES.values.map { |outcome| outcome[:callback] }.freeze

  before_action :set_charge

  def show
  end

  # The customer presses "Bayar" (no outcome = paid), or one of the test buttons sends an outcome.
  # The gateway records the result, then notifies the store via a callback.
  def update
    outcome = OUTCOMES[params.fetch(:outcome, "paid")]
    unless outcome
      redirect_to fake_gateway_charge_path(@charge.external_id), alert: "Hasil pembayaran tidak dikenal."
      return
    end

    if @charge.public_send(outcome[:change])
      FakeGateway::DeliverWebhookJob.perform_later(@charge.id, outcome[:callback])
      notice = outcome[:notice]
    else
      notice = "Tagihan ini sudah diproses."
    end

    # return_url is built by the store itself; a real gateway also sends the customer back to a store-owned URL
    # url_from gives the url back only when it points to our own host, otherwise nil (then: the home page)
    redirect_to url_from(@charge.return_url) || root_path, notice: notice, status: :see_other
  end

  # Sends a callback again, of any payment type, even one that does not match the charge status.
  # This is how we test that the store survives duplicate and out-of-order callbacks.
  def resend
    type = params[:type]

    if RESENDABLE_TYPES.include?(type)
      FakeGateway::DeliverWebhookJob.perform_later(@charge.id, type)
      redirect_to fake_gateway_charge_path(@charge.external_id), notice: "Callback #{type} dijadwalkan untuk dikirim ulang."
    else
      redirect_to fake_gateway_charge_path(@charge.external_id), alert: "Jenis callback tidak dikenal."
    end
  end

  # Test switch: decides whether the refunds the store asks for later succeed or fail.
  # Only the next refunds are affected; a refund already answered keeps its answer.
  def refund_outcome
    case params[:refund_outcome]
    when "succeeded", "failed"
      @charge.update!(fail_refunds: params[:refund_outcome] == "failed")
      redirect_to fake_gateway_charge_path(@charge.external_id),
                  notice: "Refund berikutnya untuk tagihan ini akan #{@charge.fail_refunds? ? 'gagal' : 'berhasil'}."
    else
      redirect_to fake_gateway_charge_path(@charge.external_id), alert: "Hasil refund tidak dikenal."
    end
  end

  private

  def set_charge
    @charge = FakeGateway::Charge.find_by!(external_id: params[:external_id])
  end
end
