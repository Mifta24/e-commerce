class Admin::ProductsController < Admin::BaseController
  before_action :set_product, only: %i[edit update destroy]

  def index
    @categories = Category.order(:name)
    @selected_category = @categories.find_by(id: params[:category])

    @products = Product.search(params[:q])
                       .includes(:category).with_attached_image
                       .order(created_at: :desc, id: :desc)
    @products = @products.where(category: @selected_category) if @selected_category
    @products = @products.low_stock if params[:stock] == "low"
    @products = @products.out_of_stock if params[:stock] == "out"
    @products = @products.page(params[:page]).per(20)
  end

  def new
    @product = Product.new
  end

  def create
    @product = Product.new(product_params)
    if save_with_audit
      redirect_to admin_products_path, notice: "Produk berhasil dibuat."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if save_with_audit
      redirect_to admin_products_path, notice: "Produk berhasil diperbarui."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    if destroy_with_audit
      redirect_to admin_products_path, notice: "Produk berhasil dihapus.", status: :see_other
    else
      # destroy fails if the product was ever ordered (order_items uses restrict_with_error)
      redirect_to admin_products_path, status: :see_other,
        alert: "Produk tidak bisa dihapus karena sudah pernah dipesan. Ubah stoknya jadi 0 kalau tidak dijual lagi."
    end
  end

  private

  # Saves and writes the audit entry in ONE transaction: there is never a price change without a log.
  def save_with_audit
    Product.transaction do
      next false unless assign_image_attributes(@product, product_params, :image) && @product.save

      @product.audit_save!
      true
    end
  end

  def destroy_with_audit
    Product.transaction do
      next false unless @product.destroy

      @product.audit_destroy!
      true
    end
  end

  def set_product
    @product = Product.find(params.expect(:id))
  end

  def product_params
    attributes = params.require(:product).permit(:name, :description, :price, :stock, :category_id, :image)
    require_file_uploads(attributes, :image)
  end
end
