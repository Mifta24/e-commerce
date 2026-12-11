require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  # (The scaffold used User.take with fixtures; fixtures are disabled in this project, so we create the user.)
  setup { @user = User.create!(name: "Budi", email_address: "budi@example.com", password: "password") }

  test "new" do
    get new_session_path
    assert_response :success
  end

  test "create with valid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "password" }

    assert_redirected_to root_path
    assert cookies[:session_id]
  end

  test "create as admin redirects to admin dashboard" do
    admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)

    post session_path, params: { email_address: admin.email_address, password: "password" }

    assert_redirected_to admin_root_path
  end

  test "create as admin still honors the return_to url" do
    admin = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)

    get admin_orders_path
    post session_path, params: { email_address: admin.email_address, password: "password" }

    assert_redirected_to admin_orders_url
  end

  test "create with invalid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "wrong" }

    assert_redirected_to new_session_path
    assert_nil cookies[:session_id]
  end

  test "destroy" do
    sign_in_as(@user)

    delete session_path

    assert_redirected_to new_session_path
    assert_empty cookies[:session_id]
  end
end
