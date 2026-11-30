# Tanda tangan HMAC untuk callback. Format header: "t=<unix_ts>,v1=<hex>"
# di mana v1 = HMAC-SHA256(secret, "#{t}.#{body}").
module FakeGateway::Signature
  TOLERANCE = 300 # detik; callback yang lebih tua/lebih maju dari ini ditolak (cegah replay)

  def self.sign(body, secret:, timestamp: Time.current.to_i)
    raise ArgumentError, "secret tidak boleh kosong" if secret.blank?

    "t=#{timestamp},v1=#{hitung(body, secret, timestamp)}"
  end

  # Lolos -> true. Gagal -> Gateway::InvalidSignature.
  def self.verify!(body, header, secret:, now: Time.current)
    raise Gateway::InvalidSignature, "secret kosong" if secret.blank?

    # bagian tanpa "=" diabaikan, supaya header sembarang berujung InvalidSignature, bukan error lain
    bagian    = header.to_s.split(",").filter_map { |s| kunci, nilai = s.split("=", 2); [ kunci, nilai ] if nilai }.to_h
    timestamp = bagian["t"]
    tanda     = bagian["v1"]

    raise Gateway::InvalidSignature, "header rusak" unless timestamp&.match?(/\A\d+\z/) && tanda.present?
    raise Gateway::InvalidSignature, "timestamp di luar batas" if (now.to_i - timestamp.to_i).abs > TOLERANCE

    # perbandingan waktu konstan: tidak membocorkan berapa karakter yang sudah cocok
    benar = hitung(body, secret, timestamp)
    raise Gateway::InvalidSignature, "tanda tangan salah" unless ActiveSupport::SecurityUtils.secure_compare(benar, tanda)

    true
  end

  def self.hitung(body, secret, timestamp)
    OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")
  end
  private_class_method :hitung
end
