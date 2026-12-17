class MessagePhotosController < ApplicationController
  def show
    # Find the message by ID, ensuring it's accessible to the current user
    message = accessible_messages.find(params[:id])
    photo = message.photo
    raise ActiveRecord::RecordNotFound unless photo.attached?

    data = params[:size] == "small" ? small_photo(photo) : photo.download

    # Set headers to prevent caching of the photo
    no_store
    # Send the photo data with appropriate headers for inline display
    send_data data, type: photo.content_type, disposition: "inline", filename: photo.filename.to_s
  end

  private

  def small_photo(photo)
    # resize to 300x300 while keeping the original aspect ratio, so the longest side is 300px.
    photo.variant(:small).processed.download
    rescue Vips::Error
      photo.download # fallback: send the original photo if resizing fails
  end

  def accessible_messages
    # admin: all messages. buyer: only messages in their own conversation
    if admin?
      Message.all
    else
       Message.where(conversation: current_user.conversation)
    end
  end
end