class Admin::MessagesController < Admin::BaseController
  before_action :set_conversation, only: :create
  def create
    attributes = require_file_uploads(params.expect(message: [ :body, :photo ]), :photo)

    message = @conversation.messages.new(body: attributes[:body], photo: attributes[:photo], user: current_user)
    if message.save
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
