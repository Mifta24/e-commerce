class OrdersController < ApplicationController
  before_action :require_filled_cart, only: %i[new create]
  rate_limit to: 5, within: 1.minute, only: :create, by: -> { current_user.id },
     with: -> { redirect_to cart_path, alert: "Terlalu banyak pesanan. Coba lagi sebentar." }



  def index
    @orders = current_user.orders.includes(:payments).order(created_at: :desc, id: :desc).page(params[:page]).per(10).load
  end

  def show
    @order = current_user.orders.find(params[:id])
    if params[:format] == "turbo_stream" && params[:payment_id].present?
      payment = @order.latest_payment
      if @order.pending? && payment&.waiting? && payment.id.to_s == params[:payment_id]
        return head :no_content
      end

      return render turbo_stream: turbo_stream.refresh(request_id: nil)
    end

    # the product of the order's first item
    @product = @order.order_items.first&.product
    @my_rating = current_user&.ratings&.find_by(product: @product)
    # rating opens only once THIS order is completed; purchased? looks at all of the user's orders,
    # so on its own it would open the form for a new order whose product was received earlier
    @can_rate = @order.completed? && current_user.purchased?(@product)
  end

  def new
    @cart = current_cart
    @addresses = current_user.addresses
  end

  def create
    address = current_user.addresses.find_by(id: params[:address_id])

    if address.nil?
      redirect_to new_order_path, alert: "Pilih alamat pengiriman dulu."
    else
      order = Order.checkout(user: current_user, cart: current_cart, address: address)

      # If the order was created, send the user to the order detail page. Otherwise go back to the cart with the error message.
      if order.persisted?
        redirect_to order_path(order), notice: "Pesanan berhasil dibuat.", status: :see_other
      else
        redirect_to cart_path, alert: order.errors.full_messages.to_sentence
      end
    end
  end

  # A customer may only cancel an order that is unpaid and has no payment
  # proof awaiting verification.
  def cancel
    order = current_user.orders.find(params[:id])

    if order.cancelable_by_customer? && order.cancel
      redirect_to order_path(order), notice: "Pesanan dibatalkan."
    else
      redirect_to order_path(order), alert: "Pesanan ini tidak bisa dibatalkan."
    end
  end

  # The customer marks the order as received
  def receive
    order = current_user.orders.find(params[:id])

    if order.receive
      redirect_to order_path(order), notice: "Pesanan selesai. Terima kasih!"
    else
      redirect_to order_path(order), alert: "Pesanan ini tidak bisa diselesaikan."
    end
  end

  private

  def require_filled_cart
    if current_cart.nil? || current_cart.cart_items.empty?
      redirect_to cart_path, alert: "Keranjang kamu masih kosong."
    end
  end
end
