# Katalog toko untuk pembeli: hanya melihat. Mengelola produk ada di Admin::ProductsController.
class ProductsController < ApplicationController
  allow_unauthenticated_access # katalog terbuka untuk umum

  def index
    @categories = Category.order(:name)
    @selected_category = @categories.find_by(id: params[:category])
    # Filter opsional lewat ?category=ID. ID yang tidak dikenal dianggap "Semua".
    @products = Product.search(params[:q]).order(created_at: :desc, id: :desc)
    @products = @products.where(category: @selected_category) if @selected_category
    @products = @products.page(params[:page]).per(12)
  end

  def show
    @product = Product.find(params.expect(:id))
    # komentar utama saja; balasan ikut dimuat sekaligus lewat includes (menghindari N+1)
    @comments = @product.comments.utama.includes(:user, replies: :user).order(created_at: :desc, id: :desc)
    .page(params[:reply_page]).per(5)
    # jumlah diskusi hanya menghitung yang tampil (utama + balasan)
    @jumlah_diskusi = @product.comments.tampil.count
    # boleh_menilai adalah variabel instance yang menentukan apakah pengguna saat ini diizinkan untuk memberikan penilaian pada produk tertentu. Nilai ini akan digunakan di tampilan (view) untuk menampilkan atau menyembunyikan opsi penilaian.
    # current_user&.sudah_membeli?(@product) memeriksa apakah pengguna saat ini sudah membeli produk tersebut. Jika pengguna belum login, current_user akan menjadi nil, sehingga operator safe navigation (&.) digunakan untuk menghindari kesalahan. Jika pengguna sudah membeli produk,
    @boleh_menilai = current_user&.sudah_membeli?(@product) || false
    @rating_saya= current_user&.ratings&.find_by(product: @product)
    @ulasan = @product.ratings.bertulis.includes(:user)
                  .order(created_at: :desc, id: :desc)
                  .page(params[:ulasan_page]).per(5)
  end
end
