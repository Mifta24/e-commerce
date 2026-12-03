class ConversationsController < ApplicationController
  def show
    @conversation = Conversation.untuk(current_user)
    @pesan = @conversation.pesan_tampil
    @konteks = Message.cari_konteks(current_user,
                                    product_id: params[:product_id],
                                    order_id: params[:order_id])
  end
end