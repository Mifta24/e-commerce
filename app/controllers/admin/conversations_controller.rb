class Admin::ConversationsController < Admin::BaseController
  def index
    # only conversations that already have messages, newest first
    @conversations = Conversation.where.not(last_message_at: nil).includes(:user).order(last_message_at: :desc)
  end

  def show
    @conversation = Conversation.find(params[:id])
    @messages = @conversation.recent_messages
  end
end
