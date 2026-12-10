require "test_helper"

# Task 3: the service worker file and the "Pengaturan notifikasi" page.
#
# The page holds the push-subscription Stimulus controller (the "Aktifkan / Matikan" buttons).
# The browser needs the VAPID PUBLIC key to subscribe, so the page hands it over in a data attribute.
# The PRIVATE key must never reach the browser: whoever has it can push to every customer.
class NotificationSettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @original_vapid = Rails.configuration.x.vapid.dup
    Rails.configuration.x.vapid = ActiveSupport::OrderedOptions.new.merge!(
      public_key: "test-public-key", private_key: "test-private-key", subject: "mailto:admin@localhost"
    )
  end

  teardown do
    Rails.configuration.x.vapid = @original_vapid
  end

  # --- service worker ---------------------------------------------------------

  # It must live at the site ROOT: a service worker only controls pages under its own path,
  # so /assets/service-worker.js could never handle a push for /orders/12.
  # It is public (no login): the browser fetches it on its own, also when no page is open.
  test "serves the service worker at the site root" do
    get "/service-worker.js"

    assert_response :success
    assert_includes response.body, 'addEventListener("push"'
    assert_includes response.body, 'addEventListener("notificationclick"'
  end

  # --- settings page ----------------------------------------------------------

  test "settings page requires login" do
    get notification_settings_path

    assert_redirected_to new_session_path
  end

  test "settings page passes the VAPID public key to the browser, never the private key" do
    sign_in_as @user

    get notification_settings_path

    assert_response :success
    assert_select "[data-controller~='push-subscription'][data-push-subscription-public-key-value='test-public-key']"
    assert_select "[data-push-subscription-target='enableButton']"
    assert_select "[data-push-subscription-target='disableButton']"
    assert_select "[data-push-subscription-target='status']"
    assert_not_includes response.body, "test-private-key"
  end

  # Review Focus 5. A fresh clone (or production, for now) has no keys: say so instead of
  # showing a button that can only fail.
  test "settings page says push is unavailable when VAPID keys are missing" do
    Rails.configuration.x.vapid.public_key = ""
    sign_in_as @user

    get notification_settings_path

    assert_response :success
    assert_includes response.body, "Notifikasi push belum tersedia"
    assert_select "[data-controller~='push-subscription']", count: 0
  end

  test "the profile page links to the notification settings" do
    sign_in_as @user

    get profile_path

    assert_select "a[href='#{notification_settings_path}']"
  end
end
