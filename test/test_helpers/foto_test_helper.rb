require "base64"

# Bahan tes untuk lampiran foto: PNG 1x1 sungguhan dan pembuat berkas unggahan
module FotoTestHelper
  PNG_KECIL = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")

  # berkas seperti yang dikirim browser lewat form (untuk request controller)
  def foto_unggahan(isi: PNG_KECIL, tipe: "image/png", nama: "bukti.png")
    Rack::Test::UploadedFile.new(StringIO.new(isi), tipe, original_filename: nama)
  end

  # pesan berfoto yang langsung tersimpan; **foto diteruskan ke foto_unggahan
  def buat_pesan_foto(percakapan:, user:, body: "", **foto)
    percakapan.messages.create!(user: user, body: body, photo: foto_unggahan(**foto))
  end
end
