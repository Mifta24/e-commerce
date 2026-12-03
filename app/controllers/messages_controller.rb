class MessagesController < ApplicationController
  # batas tulis: 10 pesan per menit per pengguna (polanya sama dengan CommentsController)
  rate_limit to: 10, within: 1.minute, only: :create, by: -> { current_user.id },
    with: -> { tolak_terlalu_sering }

  def create
    percakapan = Conversation.untuk(current_user)
    atribut = params.expect(message: [ :body ])
    konteks = Message.cari_konteks(current_user, product_id: params[:product_id], order_id: params[:order_id])

    pesan = percakapan.messages.new(body: atribut[:body], user: current_user, context: konteks)
    #  jika pesan di simpan
    if pesan.save
      # respond_to block untuk mendukung Turbo Streams dan HTML biasa
      respond_to do |format|
        format.turbo_stream do # untuk Turbo Streams: broadcast ke semua peserta percakapan, supaya mereka bisa menerima pesan baru secara real-time
          # render turbo_stream: turbo_stream.append("chat-messages", partial: "messages/message", locals: { pesan: pesan })
          render turbo_stream: [
            turbo_stream.append("messages", partial: "messages/message", locals: { message: pesan }),
            turbo_stream.update("chat-error", ""),        # bersihkan error lama
            turbo_stream.remove("chat-konteks"),          # lepas chip "Tentang: ..."
            turbo_stream.remove("chat-konteks-field")     # lepas id produk/pesanan
          ]
        end
        format.html { redirect_to conversation_path, notice: "Berhasil mengirim pesan." }
      end
    else
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.update("chat-error", pesan.errors.full_messages.to_sentence), status: :unprocessable_content
        end
        format.html { redirect_to conversation_path, alert: pesan.errors.full_messages.to_sentence }
       end
    end
  end

  private

  def tolak_terlalu_sering
    alasan = "Terlalu banyak pesan. Coba lagi sebentar."

    respond_to do |format|
      format.turbo_stream { render turbo_stream:  turbo_stream.update("chat-error", alasan), status: :too_many_requests }
      format.html { redirect_to conversation_path, alert: alasan }
    end
  end
end
