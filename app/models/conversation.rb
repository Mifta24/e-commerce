# Satu percakapan per pembeli dengan toko. Semua admin berbagi percakapan yang sama.
class Conversation < ApplicationRecord
  # jumlah pesan terakhir yang ditampilkan di halaman chat
  TAMPIL = 50

  belongs_to :user
  has_many :messages, dependent: :destroy

  # lapisan kedua setelah indeks unik di database: pesan error yang rapi, bukan exception
  validates :user_id, uniqueness: true

  # percakapan dibuat malas: baru ada saat pembeli pertama kali membutuhkannya
  def self.untuk(user)
    find_or_create_by!(user: user)
  end

  # 50 pesan terakhir, diurutkan dari yang lama ke yang baru (urutan baca di layar).
  # Diambil terbaru dulu (desc + limit), lalu dibalik. id jadi penentu kalau waktunya sama.
  def pesan_tampil
    messages.includes(:user, :context).order(created_at: :desc, id: :desc).limit(TAMPIL).reverse
  end
end
