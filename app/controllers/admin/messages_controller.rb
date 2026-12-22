class Admin::MessagesController < Admin::BaseController
  # replies per minute per admin (a stolen admin session or a script must not be able to flood the chat)
  rate_limit to: 30, within: 1.minute, only: :create, by: -> { current_user.id },
             with: -> { reject_if_rate_limited }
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
            turbo_stream.update("chat-error", "")        # clear the old error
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

  # Same two answers as the customer chat: the chat form shows the error in place (turbo stream),
  # a plain request goes back to the conversation with a flash.
  def reject_if_rate_limited
    error_message = "Terlalu banyak pesan. Coba lagi sebentar."

    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.update("chat-error", error_message), status: :too_many_requests }
      format.html { redirect_to admin_conversation_path(params[:conversation_id]), alert: error_message }
    end
  end
end
