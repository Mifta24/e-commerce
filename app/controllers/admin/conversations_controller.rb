class Admin::ConversationsController < Admin::BaseController
  def index
    # only conversations that already have messages, newest first
    @conversations = Conversation.where.not(last_message_at: nil).includes(:user).order(last_message_at: :desc)
    @unread_counts = Message.unread_for(current_user).group(:conversation_id).count
  end

  def show
    @conversation = Conversation.find(params[:id])
    @conversation.mark_read_by(current_user)
    @messages = @conversation.recent_messages
  end
end
