class MessagePhotosController < ApplicationController
  def show
    pesan = pesan_yang_boleh_dilihat.find(params[:id])
    foto = pesan.photo
    raise ActiveRecord::RecordNotFound unless foto.attached?

    isi = params[:ukuran] == "kecil" ? small_photo(foto) : foto.download

    expires_in 1.hour
    send_data isi, type: foto.content_type, disposition: "inline", filename: foto.filename.to_s
  end

  private

  def small_photo(foto)
    # resize ke 300x300, tapi tetap mempertahankan rasio asli. Jadi sisi terpanjang 300px.
    foto.variant(:small).processed.download
    rescue Vips::Error
      foto.download # fallback: kirim foto asli kalau resize gagal
  end

  def pesan_yang_boleh_dilihat
    # admin: semua pesan. pembeli: hanya pesan di percakapannya sendiri
    if admin?
      Message.all
    else
       Message.where(conversation: current_user.conversation)
    end
  end
end