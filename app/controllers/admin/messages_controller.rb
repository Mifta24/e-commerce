class Admin::MessagesController < ApplicationController
  def create
    percakapan = Conversation.untuk(current_user)
    atribut = params.expect(message: [:body])
    konteks = Message.cari_konteks(current_user, conversation_id: params[:conversation_id], product_id: params[:product_id], order_id: params[:order_id])

    pesan = percakapan.messages.new(body: atribut[:body], user: current_user, context: konteks)
    if pesan.save
      redirect_to admin_conversation_path(percakapan), notice: "Berhasil mengirim pesan."
    else
      redirect_to admin_conversation_path(percakapan), alert: pesan.errors.full_messages.to_sentence
    end
  end
end
