class MessagesController < ApplicationController
  # batas tulis: 10 pesan per menit per pengguna (polanya sama dengan CommentsController)
  rate_limit to: 10, within: 1.minute, only: :create, by: -> { current_user.id },
    with: -> { redirect_to conversation_path, alert: "Terlalu banyak pesan. Coba lagi sebentar." }

  def create
    percakapan = Conversation.untuk(current_user)
    atribut = params.expect(message: [:body])
    konteks = Message.cari_konteks(current_user, product_id: params[:product_id], order_id: params[:order_id])

    pesan = percakapan.messages.new(body: atribut[:body], user: current_user, context: konteks)
    if pesan.save
      redirect_to conversation_path, notice: "Berhasil mengirim pesan."
    else
      redirect_to conversation_path, alert: pesan.errors.full_messages.to_sentence
    end
  end
end