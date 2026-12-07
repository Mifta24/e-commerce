require "base64"

# Fixtures for photo attachments: a real 1x1 PNG and a builder for uploaded files
module PhotoTestHelper
  SMALL_PNG = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")

  # file as sent by the browser through a form (for controller requests)
  def uploaded_photo(content: SMALL_PNG, type: "image/png", name: "bukti.png")
    Rack::Test::UploadedFile.new(StringIO.new(content), type, original_filename: name)
  end

  # photo message that is saved right away; **photo is forwarded to uploaded_photo
  def create_photo_message(conversation:, user:, body: "", **photo)
    conversation.messages.create!(user: user, body: body, photo: uploaded_photo(**photo))
  end
end
