require "test_helper"

# Task 2: the browser sends its push subscription here after the user clicks "Aktifkan" (Task 3).
#
#   POST   /push_subscription  { push_subscription: { endpoint:, keys: { p256dh:, auth: } } }
#   DELETE /push_subscription  { endpoint: }
#
# The POST body is exactly what the browser's PushSubscription#toJSON() returns, wrapped in
# push_subscription. (toJSON also has "expirationTime"; params.expect simply drops it.)
#
# Security rule, same as NotificationsController: a user only ever touches THEIR OWN subscriptions.
class PushSubscriptionsControllerTest < ActionDispatch::IntegrationTest
  ENDPOINT = "https://push.example/device-1".freeze

  setup do
    @user  = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
  end

  def subscription_params(endpoint: ENDPOINT, p256dh: "p256dh-key", auth: "auth-secret")
    { push_subscription: { endpoint: endpoint, expirationTime: nil, keys: { p256dh: p256dh, auth: auth } } }
  end

  def subscribe_other(endpoint: ENDPOINT)
    @other.push_subscriptions.create!(endpoint: endpoint, p256dh: "old-key", auth: "old-secret")
  end

  # --- login required ---------------------------------------------------------

  test "a guest is sent to the login page" do
    post push_subscription_path, params: subscription_params, as: :json

    assert_redirected_to new_session_path
    assert_equal 0, PushSubscription.count
  end

  # --- create -----------------------------------------------------------------

  test "saves the subscription for the current user" do
    sign_in_as @user

    assert_difference "@user.push_subscriptions.count", 1 do
      post push_subscription_path, params: subscription_params, as: :json,
                                   headers: { "User-Agent" => "Firefox Test" }
    end

    assert_response :created
    subscription = @user.push_subscriptions.sole
    assert_equal ENDPOINT, subscription.endpoint
    assert_equal "p256dh-key", subscription.p256dh
    assert_equal "auth-secret", subscription.auth
    assert_equal "Firefox Test", subscription.user_agent # so the user can tell their devices apart later
  end

  # The Stimulus controller may send the same subscription again (page reload, second click).
  test "subscribing the same endpoint twice keeps one row" do
    sign_in_as @user
    post push_subscription_path, params: subscription_params, as: :json

    assert_no_difference "PushSubscription.count" do
      post push_subscription_path, params: subscription_params(p256dh: "new-key"), as: :json
    end

    assert_response :created
    assert_equal "new-key", PushSubscription.sole.p256dh # the browser's latest keys win
  end

  # Review Focus 3. Sari used this browser, logged out, and Budi logged in on the same browser.
  # The browser keeps ONE endpoint, so if the row stayed Sari's, Budi's order updates would
  # never arrive here and Sari's private order updates WOULD pop up on Budi's screen.
  test "an endpoint used by another user moves to the current user" do
    subscribe_other
    sign_in_as @user

    assert_no_difference "PushSubscription.count" do
      post push_subscription_path, params: subscription_params, as: :json
    end

    assert_response :created
    assert_equal @user, PushSubscription.find_by!(endpoint: ENDPOINT).user
    assert_empty @other.push_subscriptions.reload
  end

  # Right shape, missing content: params.expect lets it through, the model validation rejects it.
  test "rejects a subscription without keys" do
    sign_in_as @user

    assert_no_difference "PushSubscription.count" do
      post push_subscription_path, params: { push_subscription: { endpoint: ENDPOINT } }, as: :json
    end

    assert_response :unprocessable_content
  end

  # Wrong shape: params.expect raises ParameterMissing, which Rails turns into 400 by itself.
  # Careful: for JSON, Rails' params wrapper copies top-level keys that match a PushSubscription
  # column (like "endpoint") into params[:push_subscription]. So we send a key that is NOT a column.
  test "rejects a request without push_subscription" do
    sign_in_as @user

    post push_subscription_path, params: { subscription: { endpoint: ENDPOINT } }, as: :json

    assert_response :bad_request
    assert_equal 0, PushSubscription.count
  end

  # --- destroy ----------------------------------------------------------------

  test "deletes the current user's subscription for that endpoint" do
    sign_in_as @user
    @user.push_subscriptions.create!(endpoint: ENDPOINT, p256dh: "k", auth: "a")

    assert_difference "PushSubscription.count", -1 do
      delete push_subscription_path, params: { endpoint: ENDPOINT }, as: :json
    end

    assert_response :no_content
  end

  # Knowing someone's endpoint must not let you switch off their notifications.
  test "does not delete another user's subscription" do
    subscribe_other
    sign_in_as @user

    assert_no_difference "PushSubscription.count" do
      delete push_subscription_path, params: { endpoint: ENDPOINT }, as: :json
    end

    assert_response :no_content # same answer as "not found": we do not reveal that the endpoint exists
  end

  # The browser may already have forgotten the row (e.g. it was cleaned up after a 410).
  test "deleting an unknown endpoint is not an error" do
    sign_in_as @user

    delete push_subscription_path, params: { endpoint: "https://push.example/unknown" }, as: :json

    assert_response :no_content
  end
end
