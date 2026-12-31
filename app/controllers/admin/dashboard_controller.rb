class Admin::DashboardController < Admin::BaseController
  # PERIODS lists the time windows (in days) available for the sales statistics: 7, 30 or 90 days.
  PERIODS = [7, 30, 90].freeze
  def show
    # only accept 7, 30 or 90; any other value (or none) falls back to 30
    @days = PERIODS.include?(params[:days].to_i) ? params[:days].to_i : 30

    # sales within the selected period (orders that have been paid)
    sales = Order.sold.within_days(@days)
    @chart = Order.daily_sales(@days)
    @revenue = @chart.sum { |day| day[:total] }
    @order_count = @chart.sum { |day| day[:count] }

    # work waiting for the admin
    @needs_verification = Payment.submitted.count
    @needs_shipping = Order.paid.count

    # best sellers: units sold are summed from quantity and exposed as the virtual column "sold"
    @best_sellers = Product
      .joins(order_items: :order)
      .merge(sales)
      .group("products.id")
      .select("products.*, SUM(order_items.quantity) AS sold")
      .order("sold DESC")
      .limit(5)
      .load

    @low_stock_count = Product.low_stock.order(:stock, :name).limit(10).load
    @out_of_stock_count = Product.out_of_stock.count

    @recent_orders = Order.includes(:user, :payments).order(created_at: :desc, id: :desc).limit(5).load
  end
end
 