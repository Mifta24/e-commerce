require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "downcases and strips email_address" do
    user = User.new(email_address: " DOWNCASED@EXAMPLE.COM ")
    assert_equal("downcased@example.com", user.email_address)
  end

  # ---- total_belanja mengecualikan pesanan yang direfund (retur tahap 5, Task 3) ----

  def siapkan_pesanan_dengan_refund
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)

    @utuh       = buat_pesanan_selesai
    @requested  = buat_pesanan_selesai.tap { |pesanan| buat_refund(pesanan, status: :requested) }
    @succeeded  = buat_pesanan_selesai.tap { |pesanan| buat_refund(pesanan, status: :succeeded) }
    @failed     = buat_pesanan_selesai.tap { |pesanan| buat_refund(pesanan, status: :failed) }
    @pending    = buat_pesanan(user: @user, produk: @produk, status: :pending)
  end

  test "total_belanja tidak menghitung pesanan yang direfund (requested dan succeeded)" do
    siapkan_pesanan_dengan_refund

    pelanggan = User.dengan_statistik.find(@user.id)

    # utuh (10.000) + failed (10.000); requested, succeeded, dan pending tidak terhitung
    assert_equal 20_000, pelanggan.total_belanja
  end

  test "total_belanja tetap menghitung pesanan dengan refund failed" do
    @user   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @produk = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    gagal   = buat_pesanan_selesai
    buat_refund(gagal, status: :failed)

    assert_equal 10_000, User.dengan_statistik.find(@user.id).total_belanja
  end

  test "jumlah_pesanan tetap menghitung semua pesanan termasuk yang direfund" do
    siapkan_pesanan_dengan_refund

    assert_equal 5, User.dengan_statistik.find(@user.id).jumlah_pesanan
  end

  test "total_belanja sama dengan jumlah total pada Order.laku untuk pelanggan itu" do
    siapkan_pesanan_dengan_refund

    assert_equal Order.laku.where(user: @user).sum(:total), User.dengan_statistik.find(@user.id).total_belanja
  end

  test "pelanggan tanpa pesanan tetap muncul dengan total_belanja dan jumlah_pesanan 0" do
    kosong = User.create!(name: "Kosong", email_address: "kosong@example.com", password: "password")

    pelanggan = User.dengan_statistik.find(kosong.id)

    assert_equal 0, pelanggan.total_belanja
    assert_equal 0, pelanggan.jumlah_pesanan
  end

  test "refund pelanggan lain tidak memengaruhi total_belanja" do
    siapkan_pesanan_dengan_refund
    lain   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    punya_lain = buat_pesanan_selesai(user: lain)

    assert_equal 10_000, User.dengan_statistik.find(lain.id).total_belanja
    assert_includes Order.laku, punya_lain
  end
end
