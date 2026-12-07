require "test_helper"

# Sidekiq Web UI (/sidekiq) shows every job in the queue, including its arguments (order ids, etc.).
# So it must only be reachable by admins. These tests protect that rule.
#
# ActionDispatch::IntegrationTest sends real requests through the whole Rails stack
# (routes -> constraints -> controllers), which is exactly what we need: the guard is a
# routing constraint, not a controller, so a controller test could not exercise it.
class SidekiqWebTest < ActionDispatch::IntegrationTest
  setup do
    # Users are created inside each test file (fixtures are disabled in test_helper.rb).
    @customer = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @admin    = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
  end

  # Why 404 and not a redirect to the login page?
  # A routing constraint that does not match makes Rails behave as if the route does not exist.
  # That is intended: to a stranger, /sidekiq should look like any other unknown URL, so the page
  # is not even revealed to exist.
  test "a guest gets 404" do
    get "/sidekiq"

    assert_response :not_found
  end

  test "a signed-in customer gets 404" do
    sign_in_as @customer # helper from test/test_helpers/session_test_helper.rb: creates a session + signed cookie

    get "/sidekiq"

    assert_response :not_found
  end

  # The success case matters too. Without it, a constraint that rejects everyone
  # would make the two tests above pass while the page is unusable.
  test "a signed-in admin can open it" do
    sign_in_as @admin

    get "/sidekiq"

    assert_response :success
  end
end
