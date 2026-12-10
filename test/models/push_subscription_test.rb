require "test_helper"

# A PushSubscription is ONE browser/device that agreed to receive push notifications.
# The browser gives us three values when it subscribes (Task 3):
#   endpoint -> the device's "mailbox" URL at the push service (Google/Mozilla/Apple)
#   p256dh   -> public key used to ENCRYPT the message for this device
#   auth     -> shared secret, also used in that encryption
# The push service only forwards the encrypted message; it cannot read it.
class PushSubscriptionTest < ActiveSupport::TestCase
  setup do
    @user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @original_vapid = Rails.configuration.x.vapid.dup
  end

  # Tests below change the VAPID config; put it back so other tests see the real keys.
  teardown do
    Rails.configuration.x.vapid = @original_vapid
  end

  def build_subscription(**attrs)
    @user.push_subscriptions.build(
      endpoint: "https://push.example/abc", p256dh: "p256dh-key", auth: "auth-secret", **attrs
    )
  end

  # --- validation -----------------------------------------------------------

  test "is valid with endpoint, p256dh and auth" do
    assert build_subscription.valid?
  end

  # Without any of the three, we could never send (or decrypt) a push for this device.
  test "requires endpoint, p256dh and auth" do
    %i[endpoint p256dh auth].each do |column|
      subscription = build_subscription(column => "")

      assert_not subscription.valid?, "should be invalid without #{column}"
      assert_not_empty subscription.errors[column]
    end
  end

  # One endpoint = one device. Two rows for the same endpoint would mean the same device
  # receives every push twice (and could belong to two users at once).
  test "endpoint is unique" do
    build_subscription.save!

    duplicate = build_subscription(p256dh: "other-key", auth: "other-secret")
    assert_not duplicate.valid?
    assert_not_empty duplicate.errors[:endpoint]
  end

  # A deleted user must not keep receiving pushes on their old devices.
  test "is destroyed with its user" do
    build_subscription.save!

    assert_difference "PushSubscription.count", -1 do
      @user.destroy!
    end
  end

  # --- VAPID configuration ---------------------------------------------------

  test "vapid_configured? is true when all three keys are present" do
    Rails.configuration.x.vapid = ActiveSupport::OrderedOptions.new.merge!(
      public_key: "pub", private_key: "priv", subject: "mailto:admin@localhost"
    )

    assert PushSubscription.vapid_configured?
  end

  # A fresh clone (or production, for now) has no keys. Push must then be "off", not crash.
  # Checked one key at a time, so forgetting any one of them in vapid_configured? fails here.
  test "vapid_configured? is false when any key is blank" do
    %i[public_key private_key subject].each do |blank_key|
      keys = { public_key: "pub", private_key: "priv", subject: "mailto:admin@localhost" }.merge(blank_key => "")
      Rails.configuration.x.vapid = ActiveSupport::OrderedOptions.new.merge!(keys)

      assert_not PushSubscription.vapid_configured?, "should be false when #{blank_key} is blank"
    end
  end
end
