# The "pay" page of the fake gateway. In the real world this page belongs to Midtrans/Xendit,
# so it is deliberately open without login: the customer arrives here from the store, not as a store user.
class FakeGateway::ChargesController < ApplicationController
  allow_unauthenticated_access

  # This page belongs to the "payment provider": it looks separate from the store (no store navbar/footer).
  layout "gateway"

  before_action :set_charge

  def show
  end

  # The customer presses "Bayar": the gateway records the payment, then notifies the store via a callback.
  def update
    if @charge.pay!
      FakeGateway::DeliverWebhookJob.perform_later(@charge.id, "payment.paid")
      notice = "Pembayaran tiruan berhasil. Gateway sedang mengabari toko."
    else
      notice = "Tagihan ini sudah diproses."
    end

    # return_url is built by the store itself; a real gateway also sends the customer back to a store-owned URL
    redirect_to @charge.return_url.presence || root_path, notice: notice, allow_other_host: true
  end

  private

  def set_charge
    @charge = FakeGateway::Charge.find_by!(external_id: params[:external_id])
  end
end
