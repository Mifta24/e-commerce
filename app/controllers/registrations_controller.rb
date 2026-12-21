class RegistrationsController < ApplicationController
  allow_unauthenticated_access only: %i[new create]
  rate_limit to: 5, within: 1.minute, only: :create, by: -> { request.ip },
      with: -> { redirect_to new_registration_path, alert: "Terlalu banyak percobaan pendaftaran. Coba lagi sebentar." }

  def new
    @user = User.new
  end

  def create
    @user = User.new(user_params)
    if @user.save
      merge_guest_cart_into(@user)
      start_new_session_for @user
      redirect_to root_path, notice: "Akun berhasil dibuat."
    else
      render :new, status: :unprocessable_entity
    end
  end

  private

  def user_params
    params.expect(user: [ :name, :email_address, :password, :password_confirmation ])
  end
end
