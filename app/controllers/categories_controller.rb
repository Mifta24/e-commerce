# Category list for buyers: read-only. Category management lives in Admin::CategoriesController.
class CategoriesController < ApplicationController
  allow_unauthenticated_access # open to the public

  def index
    @categories = Category.includes(:products).order(:name)
  end

  def show
    @category = Category.find(params.expect(:id))
    @products = @category.products.order(created_at: :desc)
  end
end
