require "test_helper"

class ConversationTest < ActiveSupport::TestCase
  setup do
    @pembeli = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
  end

  test "untuk membuat percakapan sekali per user" do
    awal = Conversation.count

    pertama = Conversation.untuk(@pembeli)
    kedua = Conversation.untuk(@pembeli)

    assert_equal awal + 1, Conversation.count
    assert_equal pertama, kedua
  end

  test "user yang sama tidak bisa punya percakapan kedua" do
    Conversation.untuk(@pembeli)

    lagi = Conversation.create(user: @pembeli)

    assert_not lagi.persisted?
  end

  test "pesan_tampil memberi 50 terakhir, lama ke baru" do
    percakapan = Conversation.untuk(@pembeli)
    (1..55).each do |i|
      percakapan.messages.create!(user: @pembeli, body: "pesan #{i}", created_at: (56 - i).minutes.ago)
    end

    hasil = percakapan.pesan_tampil

    assert_equal 50, hasil.size
    assert_equal "pesan 6", hasil.first.body
    assert_equal "pesan 55", hasil.last.body
  end
end
