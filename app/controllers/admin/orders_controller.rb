class Admin::OrdersController < Admin::BaseController
  before_action :set_order, only: %i[show ship deliver complete cancel]

    def index
    @status = params[:status].to_s
    @q = params[:q].to_s.strip
    @from = parse_date(params[:from])
    @until = parse_date(params[:until])

    @orders = Order.includes(:user, :payments).order(created_at: :desc, id: :desc)
    @orders = @orders.search(@q).from_date(@from).until_date(@until)
    # the status filter is only applied when it holds a known value
    if @status == "verification"
      @orders = @orders.awaiting_verification
    elsif Order.statuses.key?(@status)
      @orders = @orders.where(status: @status)
    end
    @orders = @orders.page(params[:page]).per(20)

    # carried over to the status filter links so the search is kept when switching status
    @filter = { q: @q, from: @from, until: @until }.compact_blank
  end


  def show
    # with_attached_proof: the view calls payment.proof.attached? for each payment (one query per payment otherwise)
    @payments = @order.payments.with_attached_proof.order(:created_at, :id).load
    # Callbacks received from the gateway for this order's payments (matched by the charge id), newest first.
    @webhook_events = WebhookEvent.where(payment_external_id: @order.payments.select(:external_id))
                                  .order(created_at: :desc, id: :desc)
  end

  def deliver
    if @order.deliver
      redirect_to admin_order_path(@order), notice: "Pesanan ditandai sudah sampai."
    else
      redirect_to admin_order_path(@order), alert: "Hanya pesanan yang sedang dikirim yang bisa ditandai sampai."
    end
  end

  def ship
    if @order.ship(courier: params[:courier], tracking_number: params[:tracking_number])
      redirect_to admin_order_path(@order), notice: "Pesanan ditandai sudah dikirim."
    else
      message = @order.errors.full_messages.to_sentence.presence || "Hanya pesanan berstatus paid yang bisa dikirim."
      redirect_to admin_order_path(@order), alert: message
    end
  end


  def complete
    if @order.complete
      redirect_to admin_order_path(@order), notice: "Pesanan ditandai selesai."
    else
      redirect_to admin_order_path(@order), alert: "Pesanan ini tidak bisa diselesaikan sekarang."
    end
  end

  def cancel
    if @order.cancel
      redirect_to admin_order_path(@order), notice: "Pesanan dibatalkan dan stok dikembalikan."
    else
      redirect_to admin_order_path(@order), alert: "Pesanan ini tidak bisa dibatalkan."
    end
  end

  private

    # "2026-11-25" -> Date; blank or invalid text -> nil (the filter is ignored)
  def parse_date(text)
    Date.iso8601(text.to_s) if text.present?
  rescue Date::Error
    nil
  end

  def set_order
    @order = Order.find(params[:id])
  end
end
