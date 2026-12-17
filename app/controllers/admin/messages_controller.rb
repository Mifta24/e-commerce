class Admin::MessagesController < Admin::BaseController
  before_action :set_conversation, only: :create
  def create
    attributes = require_file_uploads(params.expect(message: [ :body, :photo ]), :photo)

    upload = attributes[:photo]
    upload_error = ImageUploadCheck.error_for(upload) if upload.present?
    message = @conversation.messages.new(
      body: attributes[:body],
      user: current_user,
    )

    message.errors.add(:photo, upload_error) if upload_error
    message.photo = upload if upload.present? && upload_error.nil?

    if upload_error.nil? && message.save
      respond_to do |format|
        format.turbo_stream do # Turbo Streams: append the new message to the sender's own page right away
          render turbo_stream: [
            turbo_stream.append("messages", partial: "messages/message", locals: { message: message }),
            turbo_stream.update("chat-error", ""),        # clear the old error
          ]
        end
        format.html { redirect_to admin_conversation_path(@conversation), notice: "Berhasil mengirim pesan." }
      end
    else
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.update("chat-error", message.errors.full_messages.to_sentence), status: :unprocessable_content
        end
        format.html { redirect_to admin_conversation_path(@conversation), alert: message.errors.full_messages.to_sentence }
       end
    end
  end

  private
  def set_conversation
    @conversation = Conversation.find(params[:conversation_id])
  end
end
