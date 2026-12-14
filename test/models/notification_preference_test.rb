require "test_helper"

# A NotificationPreference row says "push for this kind: on/off" for one user.
#
# Only rows that DIFFER from the default need to exist: no row means push is ON.
# So a new customer gets pushes without ever opening the settings page.
#
# Only six kinds can be pushed at all (NotificationPreference::KINDS). Every other kind
# (order_created, the admin kinds, ...) stays bell + email only.
class NotificationPreferenceTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
  end

  test "the pushable kinds are exactly the six customer kinds" do
    assert_equal %w[payment_confirmed payment_rejected order_shipped order_delivered unpaid_reminder refund_account_needed].sort,
                 NotificationPreference::KINDS.sort
  end

  # --- User#push_enabled_for? -------------------------------------------------

  test "order_delivered is pushable and labelled Pesanan sampai" do
    assert @user.push_enabled_for?("order_delivered")
    assert_equal "Pesanan sampai", NotificationPreference::LABELS["order_delivered"]
  end

  test "push is enabled by default for a pushable kind" do
    assert @user.push_enabled_for?("order_shipped")
  end

  test "push is disabled when the preference says so" do
    @user.notification_preferences.create!(kind: "order_shipped", push_enabled: false)

    assert_not @user.push_enabled_for?("order_shipped")
    assert @user.push_enabled_for?("payment_confirmed"), "other kinds keep their default"
  end

  test "push is enabled when the preference is explicitly on" do
    @user.notification_preferences.create!(kind: "order_shipped", push_enabled: true)

    assert @user.push_enabled_for?("order_shipped")
  end

  test "kinds outside the list are never pushable" do
    assert_not @user.push_enabled_for?("order_created")
    assert_not @user.push_enabled_for?("payment_submitted") # an admin kind
  end

  # The kind arrives as a String from the job (JSON has no symbols), but a Symbol must work too.
  test "accepts the kind as a symbol" do
    assert @user.push_enabled_for?(:order_shipped)
  end

  # --- validation -------------------------------------------------------------

  test "kind must be one of the pushable kinds" do
    preference = @user.notification_preferences.build(kind: "order_created", push_enabled: false)

    assert_not preference.valid?
    assert_not_empty preference.errors[:kind]
  end

  test "one preference per user and kind" do
    @user.notification_preferences.create!(kind: "order_shipped", push_enabled: false)
    duplicate = @user.notification_preferences.build(kind: "order_shipped", push_enabled: true)

    assert_not duplicate.valid?
    assert_not_empty duplicate.errors[:kind]
  end

  test "push_enabled defaults to true" do
    assert @user.notification_preferences.create!(kind: "order_shipped").push_enabled
  end

  test "is destroyed with its user" do
    @user.notification_preferences.create!(kind: "order_shipped", push_enabled: false)

    assert_difference "NotificationPreference.count", -1 do
      @user.destroy!
    end
  end
end
