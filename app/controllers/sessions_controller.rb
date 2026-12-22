class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[ new create ]
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_path, alert: "Try again later." }
  rate_limit to: 5, within: 3.minutes, only: :create, by: -> { params[:email_address].to_s.strip.downcase }, name: "email", with: -> { redirect_to new_session_path, alert: "Too many failed login attempts. Try again later." }

  def create
    if user = User.authenticate_by(params.permit(:email_address, :password))
    merge_guest_cart_into(user)
    User.transaction do
      start_new_session_for user
      user.audit!("admin.signed_in") if user.admin?
    end
    redirect_to after_authentication_url
    else
      redirect_to new_session_path, alert: "Try another email address or password."
    end
  end

  def destroy
    terminate_session
    redirect_to new_session_path, status: :see_other
  end
end
