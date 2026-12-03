class Admin::MessagesController < Admin::BaseController

  before_action :set_conversation, only: :create
  def create
    atribut = params.expect(message: [:body])

    pesan = @percakapan.messages.new(body: atribut[:body], user: current_user)
    if pesan.save
      redirect_to admin_conversation_path(@percakapan), notice: "Berhasil mengirim pesan."
    else
      redirect_to admin_conversation_path(@percakapan), alert: pesan.errors.full_messages.to_sentence
    end
  end

  private
  def set_conversation
    @percakapan = Conversation.find(params[:conversation_id])
  end
end
