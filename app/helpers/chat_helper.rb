module ChatHelper
  # Label konteks: tautan untuk produk, teks untuk pesanan, keterangan kalau sudah terhapus
  def nama_konteks(konteks)
    case konteks
    when Product then link_to(konteks.name, product_path(konteks))
    when Order then "Pesanan #{konteks.invoice_number || "##{konteks.id}"}"
    else "Produk/Pesanan sudah tidak tersedia"
    end
  end
end
