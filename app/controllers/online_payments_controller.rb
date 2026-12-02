class OnlinePaymentsController < ApplicationController
  def create
    order = current_user.orders.find(params[:order_id])

    # unless digunakan untuk menjalankan kode jika suatu kondisi bernilai false (atau nil), kebalikan dari if
    # unless digunakan pengecualian, jika kondisi di dalam unless terpenuhi, maka blok kode di dalamnya akan dijalankan. Dalam hal ini, jika Gateway tidak tersedia atau pesanan tidak menunggu pembayaran, maka pengguna akan diarahkan kembali ke halaman detail pesanan dengan pesan peringatan.
    unless Gateway.available? && order.awaiting_payment?
      return redirect_to order_path(order), alert: "Pesanan ini tidak sedang menunggu pembayaran."
    end

    # buat pembayaran baru di gateway, lalu arahkan ke url bayar
    payment = Payment.start_gateway_payment!(order: order, return_url: order_url(order))
    redirect_to payment.pay_url, allow_other_host: true
    
    # digunakan untuk menangkap error yang terjadi di dalam block begin..end. Jika ada error, maka akan dieksekusi kode di dalam block rescue.
  rescue ActiveRecord::RecordNotUnique
    redirect_to order_path(order), alert: "Pembayaran online sudah dibuat."

  rescue Gateway::Error
    redirect_to order_path(order), alert: "Gagal membuat pembayaran : #{$!.message}"
  end
end