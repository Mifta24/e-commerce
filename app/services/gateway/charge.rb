# Hasil membuat tagihan: id di penyedia dan ke mana pelanggan diarahkan untuk membayar.
module Gateway
  Charge = Data.define(:external_id, :pay_url)
end
