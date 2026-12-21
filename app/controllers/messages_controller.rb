class MessagesController < ApplicationController
  # write limit: 5 
  #messages per minute per user (same pattern as CommentsController)
  rate_limit to: 5, within: 1.minute, only: :create, by: -> { current_user.id },
    with: -> { reject_if_rate_limited }

  def create
    conversation = Conversation.for_user(current_user)
    attributes = require_file_uploads(params.expect(message: [ :body, :photo ]), :photo)
    context = Message.find_context(current_user, product_id: params[:product_id], order_id: params[:order_id])

   upload = attributes[:photo]
   upload_error = ImageUploadCheck.error_for(upload) if upload.present?

    message = conversation.messages.new(
      body: attributes[:body],
      user: current_user,
      context: context
    )

    message.errors.add(:photo, upload_error) if upload_error
    message.photo = upload if upload.present? && upload_error.nil?

    if upload_error.nil? && message.save
      # respond_to block to support both Turbo Streams and plain HTML
      respond_to do |format|
        format.turbo_stream do # for Turbo Streams: broadcast to all conversation participants so they receive the new message in real time
          # render turbo_stream: turbo_stream.append("chat-messages", partial: "messages/message", locals: { message: message })
          render turbo_stream: [
            turbo_stream.append("messages", partial: "messages/message", locals: { message: message }),
            turbo_stream.update("chat-error", ""),        # clear the old error
            turbo_stream.remove("chat-context"),          # remove the "Tentang: ..." chip
            turbo_stream.remove("chat-context-field")     # remove the product/order id field
          ]
        end
        format.html { redirect_to conversation_path, notice: "Berhasil mengirim pesan." }
      end
    else
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.update("chat-error", message.errors.full_messages.to_sentence), status: :unprocessable_content
        end
        format.html { redirect_to conversation_path, alert: message.errors.full_messages.to_sentence }
       end
    end
  end

  private

  def reject_if_rate_limited
    error_message = "Terlalu banyak pesan. Coba lagi sebentar."

    respond_to do |format|
      format.turbo_stream { render turbo_stream:  turbo_stream.update("chat-error", error_message), status: :too_many_requests }
      format.html { redirect_to conversation_path, alert: error_message }
    end
  end
end
