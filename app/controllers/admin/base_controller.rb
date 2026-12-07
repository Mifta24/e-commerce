# Base class for all admin controllers. Because they all inherit from it,
# the admin guard cannot be forgotten in any one of them.
class Admin::BaseController < ApplicationController
  before_action :require_admin
  layout "admin" # all admin views use the admin layout
end
