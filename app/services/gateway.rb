# Lapisan adapter ke penyedia pembayaran. Sisa aplikasi hanya bicara lewat Gateway.current dan
# dua struktur ini, tanpa tahu format asli penyedianya. Mengganti ke gateway asli = menulis adapter baru.
#
# Kontrak sebuah adapter:
#   create_charge(payment, return_url:) -> Gateway::Charge   # membuat tagihan di penyedia
#   parse_webhook(raw_body, headers)    -> Gateway::Event    # verifikasi tanda tangan + normalisasi;
#                                                            # melempar Gateway::InvalidSignature / InvalidPayload
module Gateway
  def self.current
    case Rails.configuration.x.gateway.provider
    when :fake then Gateway::Fake.new
    else raise Gateway::Error, "provider gateway tidak dikenal: #{Rails.configuration.x.gateway.provider}"
    end
  end

  # Gateway tiruan tidak boleh dipakai di production: pelanggan akan mentok di halaman yang tidak ada.
  def self.available?
    !(Rails.configuration.x.gateway.provider == :fake && Rails.env.production?)
  end
end
