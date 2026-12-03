class Admin::ConversationsController < Admin::BaseController
  def index
    # hanya yang sudah punya pesan, terbaru di atas
    @conversations = Conversation.where.not(messages: { id: nil }).includes(:user).order(created_at: :desc)
  end

  def show
    @conversation = Conversation.find(params[:id])
    @pesan = @conversation.messages.order(created_at: :asc)
  end
end