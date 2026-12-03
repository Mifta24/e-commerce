class Admin::MessagesController < Admin::BaseController
  before_action :set_conversation, only: :create
  def create
    atribut = params.expect(message: [ :body ])

    pesan = @percakapan.messages.new(body: atribut[:body], user: current_user)
    if pesan.save
      respond_to do |format|
        format.turbo_stream do # untuk Turbo Streams: broadcast ke semua peserta percakapan, supaya mereka bisa menerima pesan baru secara real-time
          render turbo_stream: [
            turbo_stream.update("chat-error", ""),        # bersihkan error lama
            turbo_stream.remove("chat-konteks"),          # lepas chip "Tentang: ..."
            turbo_stream.remove("chat-konteks-field")     # lepas id produk/pesanan
          ]
        end
        format.html { redirect_to admin_conversation_path(@percakapan), notice: "Berhasil mengirim pesan." }
      end
    else
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.update("chat-error", pesan.errors.full_messages.to_sentence), status: :unprocessable_content
        end
        format.html { redirect_to admin_conversation_path(@percakapan), alert: pesan.errors.full_messages.to_sentence }
       end
    end
  end

  private
  def set_conversation
    @percakapan = Conversation.find(params[:conversation_id])
  end
end
