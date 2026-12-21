require "test_helper"

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  test "too many sign-up attempts are redirected back to the form with a warning and create no account" do
    # the test cache stores nothing; simulate a count that is already over the limit
    RegistrationsController.cache_store.define_singleton_method(:increment) { |*, **| 99 }

    assert_no_difference -> { User.count } do
      post registration_path, params: { user: { name: "Budi", email_address: "budi@example.com",
                                                password: "password", password_confirmation: "password" } }
    end

    assert_redirected_to new_registration_path
    assert_match(/Terlalu banyak percobaan pendaftaran/, flash[:alert])
  ensure
    RegistrationsController.cache_store.singleton_class.remove_method(:increment)
  end

  test "a normal sign-up still works" do
    assert_difference -> { User.count }, 1 do
      post registration_path, params: { user: { name: "Budi", email_address: "budi@example.com",
                                                password: "password", password_confirmation: "password" } }
    end

    assert_redirected_to root_path
  end
end
