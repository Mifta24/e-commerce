class Admin::CategoriesController < Admin::BaseController
  before_action :set_category, only: %i[edit update destroy]

  def index
    # left_joins so categories without products still appear (count 0)
    @categories = Category.left_joins(:products)
                          .group("categories.id")
                          .select("categories.*, COUNT(products.id) AS product_count")
                          .order(:name)
  end

  def new
    @category = Category.new
  end

  def create
    @category = Category.new(category_params)
    if save_with_audit
      redirect_to admin_categories_path, notice: "Kategori berhasil dibuat."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    @category.assign_attributes(category_params)
    if save_with_audit
      redirect_to admin_categories_path, notice: "Kategori berhasil diperbarui."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    # products in it are not deleted: their category_id is cleared (dependent: :nullify)
    destroy_with_audit
    redirect_to admin_categories_path, notice: "Kategori berhasil dihapus.", status: :see_other
  end

  private

  # Saves and writes the audit entry in ONE transaction: there is never a category change without a log.
  def save_with_audit
    Category.transaction do
      next false unless @category.save

      @category.audit_save!
      true
    end
  end

  # Counts the products first: once the category is destroyed nothing links to it any more.
  def destroy_with_audit
    Category.transaction do
      products_count = @category.products.count
      @category.destroy!
      @category.audit_destroy!(products_count)
    end
  end

  def set_category
    @category = Category.find(params.expect(:id))
  end

  def category_params
    params.expect(category: [ :name ])
  end
end
