class PushSubscriptionsController < ApplicationController
  # Saves this browser's push subscription. Looked up by endpoint (one browser = one endpoint),
  # so if another user subscribed on this browser before, the row moves to the current user.
  def create
      data = subscription_params # Extracts the subscription parameters from the request, which include the endpoint and keys (p256dh and auth).
      subscription = PushSubscription.find_or_initialize_by(endpoint: data[:endpoint])
      subscription.assign_attributes(
                      user: current_user,
                      p256dh: data.dig(:keys, :p256dh),
                      auth: data.dig(:keys, :auth),
                      user_agent: request.user_agent
                    )
      if subscription.save
        # If the subscription is successfully saved, it responds with a 201 Created status, indicating that the subscription has been created successfully.
        head :created
      else
        render json: { errors: subscription.errors.full_messages }, status: :unprocessable_content
      end
  end

  def destroy
    current_user.push_subscriptions.find_by(endpoint: params[:endpoint])&.destroy
    head :no_content
  end

  private
  def subscription_params
    params.expect(push_subscription: [ :endpoint, { keys: [ :p256dh, :auth ] } ])
  end
end
