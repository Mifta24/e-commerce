require "test_helper"

# Authentication leaves a focused trail: admin sign-ins, and every password change or reset.
# Failed logins, customer sign-ins and sign-outs are deliberately NOT logged here: the rate limits and the
# sessions table (user agent + IP of every session) already cover them, and logging failed attempts would let
# anyone flood the audit table by sending requests.
class AuthAuditTest < ActionDispatch::IntegrationTest
  setup do
    @admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @user  = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
  end

  def logs(action) = AuditLog.where(action: action)

  def fail_audit_writes
    original = AuditLog.method(:record!)
    AuditLog.define_singleton_method(:record!) { |*, **| raise ActiveRecord::RecordInvalid }
    yield
  ensure
    AuditLog.define_singleton_method(:record!, original)
  end

  def change_password(current: "password", new_password: "newpassword")
    patch password_change_path, params: { current_password: current,
                                          user: { password: new_password, password_confirmation: new_password } }
  end

  # ---- admin sign-in ----

  test "an admin signing in is audited, with the IP address" do
    assert_difference -> { logs("admin.signed_in").count }, 1 do
      post session_path, params: { email_address: @admin.email_address, password: "password" }
    end

    log = logs("admin.signed_in").sole
    assert_equal @admin, log.auditable
    assert_equal @admin, log.actor
    assert_equal "127.0.0.1", log.ip_address
  end

  test "a customer signing in is not audited" do
    assert_no_difference -> { AuditLog.count } do
      post session_path, params: { email_address: @user.email_address, password: "password" }
    end
  end

  test "a failed login is not audited" do
    assert_no_difference -> { AuditLog.count } do
      post session_path, params: { email_address: @admin.email_address, password: "salah" }
      post session_path, params: { email_address: "tidak-ada@example.com", password: "salah" }
    end
  end

  test "an admin is not signed in when the audit entry cannot be written" do
    fail_audit_writes do
      post session_path, params: { email_address: @admin.email_address, password: "password" }
    end

    assert_response :unprocessable_content
    assert_equal 0, @admin.sessions.count
  end

  # ---- password change (signed in) ----

  test "changing the password is audited, without any password material" do
    sign_in_as @user

    assert_difference -> { logs("user.password_changed").count }, 1 do
      change_password
    end

    log = logs("user.password_changed").sole
    assert_equal @user, log.auditable
    assert_equal @user, log.actor
    assert_equal "127.0.0.1", log.ip_address
    assert_equal({}, log.details)
  end

  test "a wrong current password leaves no audit entry" do
    sign_in_as @user

    assert_no_difference -> { AuditLog.count } do
      change_password(current: "salah")
    end
  end

  test "the password is not changed when its audit entry cannot be written" do
    sign_in_as @user
    digest = @user.password_digest

    fail_audit_writes { change_password }

    assert_response :unprocessable_content
    assert_equal digest, @user.reload.password_digest
  end

  # ---- password reset (by token, nobody signed in) ----

  test "resetting the password by token is audited, and the user is the actor" do
    token = @user.password_reset_token

    assert_difference -> { logs("user.password_reset").count }, 1 do
      put password_path(token), params: { password: "newpassword", password_confirmation: "newpassword" }
    end

    log = logs("user.password_reset").sole
    assert_equal @user, log.auditable
    assert_equal @user, log.actor           # not "the system": whoever held the token acted as this user
    assert_equal "127.0.0.1", log.ip_address
  end

  test "a reset that fails validation leaves no audit entry" do
    token = @user.password_reset_token

    assert_no_difference -> { AuditLog.count } do
      put password_path(token), params: { password: "no", password_confirmation: "match" }
    end
  end

  test "the password is not reset when its audit entry cannot be written" do
    token = @user.password_reset_token
    digest = @user.password_digest

    fail_audit_writes do
      put password_path(token), params: { password: "newpassword", password_confirmation: "newpassword" }
    end

    assert_response :unprocessable_content
    assert_equal digest, @user.reload.password_digest
  end

  # ---- the IP address reaches every audit entry, not only the authentication ones ----

  test "an entry written during any request carries the IP address" do
    product = Product.create!(name: "Sneakers", price: 80_000, stock: 3)
    sign_in_as @admin

    patch admin_product_path(product), params: { product: { name: "Sneakers", price: 90_000, stock: 3 } }

    assert_equal "127.0.0.1", logs("product.updated").sole.ip_address
  end

  # ---- rate limits ----

  # The test cache stores nothing; pretend the counter of one kind of key is already over the limit.
  def over_limit_for(fragment)
    store = ActionController::Base.cache_store
    store.define_singleton_method(:increment) { |key, *, **| key.to_s.include?(fragment) ? 99 : 1 }
    yield
  ensure
    store.singleton_class.remove_method(:increment)
  end

  test "login is limited per email address, not only per IP" do
    over_limit_for(@user.email_address) do
      post session_path, params: { email_address: @user.email_address, password: "password" }

      assert_redirected_to new_session_path
      assert_match(/Try again later/, flash[:alert])
      assert_nil cookies[:session_id].presence

      # another address is not affected
      post session_path, params: { email_address: @admin.email_address, password: "password" }
      assert_not_equal "Try again later.", flash[:alert]
    end
  end

  test "the email in the limit key ignores case and spaces" do
    over_limit_for(@user.email_address) do
      post session_path, params: { email_address: "  BUDI@Example.com ", password: "password" }

      assert_match(/Try again later/, flash[:alert])
    end
  end

  test "setting a new password by token is rate limited, even when the token is wrong" do
    over_limit_for("passwords") do
      put password_path("token-ngawur"), params: { password: "newpassword", password_confirmation: "newpassword" }

      assert_redirected_to new_password_path
      assert_match(/Try again later/, flash[:alert])   # not "link is invalid": the limit is checked first
    end
  end

  test "setting a new password by token is rate limited" do
    token = @user.password_reset_token
    digest = @user.password_digest

    over_limit_for("passwords") do
      put password_path(token), params: { password: "newpassword", password_confirmation: "newpassword" }
    end

    assert_equal digest, @user.reload.password_digest
  end
end
