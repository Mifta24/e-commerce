class Admin::ConversationsController < Admin::BaseController
  def index
    # only conversations that already have messages, newest first
    @conversations = Conversation.with_messages.includes(:user).order(last_message_at: :desc, id: :desc).page(params[:page]).per(20).load
    @unread_counts = Message.unread_for(current_user).group(:conversation_id).count
  end

  def show
    @conversation = Conversation.find(params[:id])
    @conversation.mark_read_by(current_user)
    @messages = @conversation.recent_messages
  end
end
