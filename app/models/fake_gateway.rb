require "net/http" # dipakai FakeGateway.transport; tidak termuat otomatis di development

# Gateway pembayaran tiruan untuk belajar. Berperilaku seperti penyedia pembayaran sungguhan
# (Midtrans/Xendit): punya tagihan sendiri dan mengirim callback bertanda tangan ke toko.
module FakeGateway
  def self.table_name_prefix = "fake_gateway_"

  # Cara job mengirim HTTP. Dijadikan atribut supaya tes bisa menggantinya tanpa jaringan.
  mattr_accessor :transport, default: ->(url, body, headers) { Net::HTTP.post(URI(url), body, headers) }
end
