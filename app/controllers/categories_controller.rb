# Category list for buyers: read-only. Category management lives in Admin::CategoriesController.
class CategoriesController < ApplicationController
  allow_unauthenticated_access # open to the public

  def index
    @categories = Category.includes(:products).order(:name)
  end

  def show
    @category = Category.find(params.expect(:id))
    @products = @category.products.for_card.with_attached_image.order(created_at: :desc, id: :desc).page(params[:page]).per(12).load
  end
end
