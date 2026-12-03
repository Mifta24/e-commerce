class ConversationsController < ApplicationController
  def show
    return redirect_to admin_conversations_path if current_user.admin?
    @conversation = Conversation.untuk(current_user)
    @pesan = @conversation.pesan_tampil
    @konteks = Message.cari_konteks(current_user,
                                    product_id: params[:product_id],
                                    order_id: params[:order_id])
  end
end
