class Admin::ConversationsController < Admin::BaseController
  def index
    # hanya yang sudah punya pesan, terbaru di atas
    @conversations = Conversation.where.not(last_message_at: nil).includes(:user).order(last_message_at: :desc)
  end

  def show
    @conversation = Conversation.find(params[:id])
    @pesan = @conversation.pesan_tampil
  end
end
