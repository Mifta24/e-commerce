class ConversationsController < ApplicationController
  def show
    return redirect_to admin_conversations_path if current_user.admin?
    @conversation = Conversation.for_user(current_user)
    @conversation.mark_read_by(current_user)
    @messages = @conversation.recent_messages
    @context = Message.find_context(current_user,
                                    product_id: params[:product_id],
                                    order_id: params[:order_id])
  end
end
