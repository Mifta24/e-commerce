require "test_helper"

class ConversationTest < ActiveSupport::TestCase
  setup do
    @buyer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
  end

  test "for_user creates a conversation only once per user" do
    initial_count = Conversation.count

    first = Conversation.for_user(@buyer)
    second = Conversation.for_user(@buyer)

    assert_equal initial_count + 1, Conversation.count
    assert_equal first, second
  end

  test "the same user cannot have a second conversation" do
    Conversation.for_user(@buyer)

    duplicate = Conversation.create(user: @buyer)

    assert_not duplicate.persisted?
  end

  test "recent_messages returns the last 50, oldest to newest" do
    conversation = Conversation.for_user(@buyer)
    (1..55).each do |i|
      conversation.messages.create!(user: @buyer, body: "pesan #{i}", created_at: (56 - i).minutes.ago)
    end

    result = conversation.recent_messages

    assert_equal 50, result.size
    assert_equal "pesan 6", result.first.body
    assert_equal "pesan 55", result.last.body
  end
end
