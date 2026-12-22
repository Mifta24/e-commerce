# Customers are read-only (no edit/delete): deleting users or changing roles
# is too risky, and existing orders must keep their owner.
class Admin::CustomersController < Admin::BaseController
  def index
    # customers only, not admins
    @customers = User.where.not(role: 1).search(params[:q]).with_stats
    @customers =
      if params[:sort] == "spending"
        @customers.order("total_spent DESC", "users.id")
      else
        @customers.order("users.created_at DESC", "users.id DESC")
      end
    @customers = @customers.page(params[:page]).per(20)
  end

  def show
    @customer = User.with_stats.find(params[:id])
    @addresses = @customer.addresses.order(:id)
    @orders = @customer.orders.includes(:payments).order(created_at: :desc, id: :desc)
    @favorites_count = @customer.favorites.count
  end

 def unmute
   customer = User.find(params[:id])
    User.transaction do
      customer.unmute!
      customer.audit!("user.unmuted")
    end
    redirect_to admin_customer_path(customer), notice: "Bisu dibuka.", status: :see_other
 end
end
