class MessagePhotosController < ApplicationController
  def show
    # Find the message by ID, ensuring it's accessible to the current user
    message = accessible_messages.find(params[:id])
    photo = message.photo
    raise ActiveRecord::RecordNotFound unless photo.attached?


    # Set headers to prevent caching of the photo
    no_store

    if params[:size] == "small" && (variant = small_variant(photo))
      send_data variant.download, type: variant.variation.content_type,
                disposition: "inline", filename: variant.filename.to_s
    else
      blob = photo.blob
      send_data blob.download, type: blob.content_type_for_serving,
                disposition: blob.forced_disposition_for_serving || "inline",
                filename: blob.filename.to_s
    end
  end

  private

  def small_variant(photo)
    # resize to 300x300 while keeping the original aspect ratio, so the longest side is 300px.
    photo.variant(:small).processed
  rescue Vips::Error, ActiveStorage::InvariableError
      nil # fallback: send the original photo if resizing fails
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