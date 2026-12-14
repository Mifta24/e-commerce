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

  # --- Task 5: per-kind preferences -------------------------------------------
  #
  # The form sends push_kinds[] = the CHECKED kinds. An unchecked checkbox sends nothing at all,
  # so the form also sends one empty push_kinds[] = "" (a hidden field): without it, unchecking
  # every box would send no push_kinds param and the controller could not tell "all off" from "nothing sent".

  LABELS = {
    "payment_confirmed"     => "Pembayaran dikonfirmasi",
    "payment_rejected"      => "Pembayaran ditolak",
    "order_shipped"         => "Pesanan dikirim",
    "order_delivered"       => "Pesanan sampai",
    "unpaid_reminder"       => "Pengingat pembayaran",
    "refund_account_needed" => "Permintaan rekening refund"
  }.freeze

  def push_enabled(user, kind)
    user.notification_preferences.find_by!(kind: kind).push_enabled
  end

  test "shows one checkbox per pushable kind, checked by default" do
    sign_in_as @user

    get notification_settings_path

    assert_select "form[action='#{notification_settings_path}']" do
      assert_select "input[type=hidden][name='push_kinds[]'][value='']", count: 1
      assert_select "input[type=checkbox][name='push_kinds[]']", count: 6
      assert_select "input[type=checkbox][name='push_kinds[]'][checked]", count: 6
      LABELS.each do |kind, label|
        assert_select "input[type=checkbox][value='#{kind}']"
        assert_select "label", text: label
      end
    end
  end

  test "a kind the user turned off is shown unchecked" do
    @user.notification_preferences.create!(kind: "order_shipped", push_enabled: false)
    sign_in_as @user

    get notification_settings_path

    assert_select "input[type=checkbox][value='order_shipped']:not([checked])"
    assert_select "input[type=checkbox][name='push_kinds[]'][checked]", count: 5
  end

  test "saving requires login" do
    patch notification_settings_path, params: { push_kinds: [ "" ] }

    assert_redirected_to new_session_path
    assert_equal 0, NotificationPreference.count
  end

  test "saves the checked kinds as enabled and the rest as disabled" do
    sign_in_as @user

    patch notification_settings_path, params: { push_kinds: [ "", "order_shipped", "payment_rejected" ] }

    assert_redirected_to notification_settings_path
    assert_equal "Pengaturan notifikasi disimpan.", flash[:notice]
    assert push_enabled(@user, "order_shipped")
    assert push_enabled(@user, "payment_rejected")
    assert_not push_enabled(@user, "payment_confirmed")
    assert_not push_enabled(@user, "unpaid_reminder")
    assert_not push_enabled(@user, "refund_account_needed")
  end

  # Review Focus 4.
  test "unchecking every kind disables all of them" do
    sign_in_as @user

    patch notification_settings_path, params: { push_kinds: [ "" ] }

    assert_equal 6, @user.notification_preferences.count
    assert_equal [ false ], @user.notification_preferences.pluck(:push_enabled).uniq
  end

  # Saving twice must update the same six rows, not add six more.
  test "saving again updates the existing rows" do
    sign_in_as @user
    patch notification_settings_path, params: { push_kinds: [ "" ] }

    assert_no_difference "NotificationPreference.count" do
      patch notification_settings_path, params: { push_kinds: [ "", "order_shipped" ] }
    end

    assert push_enabled(@user, "order_shipped")
  end

  # A tampered form must not create rows for kinds we never push.
  test "ignores kinds outside the list" do
    sign_in_as @user

    patch notification_settings_path, params: { push_kinds: [ "", "payment_submitted", "order_shipped" ] }

    assert_not NotificationPreference.exists?(kind: "payment_submitted")
    assert push_enabled(@user, "order_shipped")
  end

  test "saving only changes the current user's preferences" do
    other = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    sign_in_as @user

    patch notification_settings_path, params: { push_kinds: [ "" ] }

    assert_empty other.notification_preferences
  end
end
