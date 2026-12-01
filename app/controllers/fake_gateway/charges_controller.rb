# Halaman "bayar" milik gateway tiruan. Di dunia nyata ini halaman milik Midtrans/Xendit,
# jadi sengaja terbuka tanpa login: pelanggan datang ke sini dari toko, bukan sebagai user toko.
class FakeGateway::ChargesController < ApplicationController
  allow_unauthenticated_access

  # Halaman milik "penyedia pembayaran": tampilannya terpisah dari toko (tanpa navbar/footer toko).
  layout "gateway"

  before_action :set_charge

  def show
  end

  # Pelanggan menekan tombol "Bayar": gateway mencatat pembayaran, lalu mengabari toko lewat callback.
  def update
    if @charge.pay!
      FakeGateway::DeliverWebhookJob.perform_later(@charge.id, "payment.paid")
      notice = "Pembayaran tiruan berhasil. Gateway sedang mengabari toko."
    else
      notice = "Tagihan ini sudah diproses."
    end

    # return_url dibuat oleh toko sendiri; gateway asli juga mengembalikan pelanggan ke URL milik toko
    redirect_to @charge.return_url.presence || root_path, notice: notice, allow_other_host: true
  end

  private

  def set_charge
    @charge = FakeGateway::Charge.find_by!(external_id: params[:external_id])
  end
end
