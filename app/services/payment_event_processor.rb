# Menerapkan event callback yang sudah terverifikasi ke pembayaran dan pesanan.
# Keputusan diambil dari STATUS SAAT INI, bukan dari isi callback saja. Itu yang membuat
# callback ganda atau tidak berurutan aman: yang sudah selesai tidak diproses dua kali.
#
# Mengembalikan :applied (ada yang berubah) atau :ignored (tidak ada yang berubah).
class PaymentEventProcessor
  def self.call(event)
    # Tahap ini hanya mengurus uang masuk. payment.failed/expired dan refund menyusul di tahap berikutnya.
    return :ignored unless event.type == "payment.paid"

    payment = Payment.find_by(external_id: event.payment_external_id)
    return :ignored unless payment # tagihan tidak dikenal: jawab sukses supaya gateway berhenti mengulang

    # Kunci baris pesanan dulu, baru periksa status. Dua callback yang tiba bersamaan akan antre:
    # yang kedua melihat pembayaran sudah confirmed dan diabaikan.
    payment.order.with_lock do
      payment.reload

      if payment.waiting? && payment.order.pending?
        payment.settle!
        :applied
      else
        # TAHAP 4/5: pesanan sudah canceled atau sudah lunas lewat jalur lain, padahal uang masuk
        # -> seharusnya refund otomatis. Sementara ini hanya diabaikan.
        :ignored
      end
    end
  end
end
