require "test_helper"

# A user's saved shipping addresses. Every action goes through current_user.addresses,
# so a user can never see or change someone else's address (they get a 404).
#
# (Rewritten from the original scaffold test, which relied on fixtures that are disabled in this project.)
class AddressesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @address = @user.addresses.create!(address_attributes)
    @others_address = @other.addresses.create!(address_attributes(recipient_name: "Sari", street: "Jl. Melati 2"))
  end

  def address_attributes(**overrides)
    { recipient_name: "Budi", phone: "08123456789", street: "Jl. Mawar 1",
      city: "Bandung", province: "Jawa Barat", postal_code: "40111" }.merge(overrides)
  end

  test "a guest is sent to the login page" do
    get addresses_path

    assert_redirected_to new_session_path
  end

  test "index lists only my addresses" do
    sign_in_as @user

    get addresses_path

    assert_response :success
    assert_includes response.body, "Jl. Mawar 1"
    assert_not_includes response.body, "Jl. Melati 2"
  end

  test "new renders the form" do
    sign_in_as @user

    get new_address_path

    assert_response :success
  end

  # The address is always attached to the logged-in user, whatever the form sends.
  test "create saves an address for the logged-in user" do
    sign_in_as @user

    assert_difference -> { @user.addresses.count }, 1 do
      post addresses_path, params: { address: address_attributes(street: "Jl. Anggrek 3") }
    end

    assert_redirected_to address_path(Address.last)
  end

  test "create with missing fields re-renders the form" do
    sign_in_as @user

    assert_no_difference "Address.count" do
      post addresses_path, params: { address: address_attributes(street: "") }
    end

    assert_response :unprocessable_content
  end

  test "show, edit and update work on my own address" do
    sign_in_as @user

    get address_path(@address)
    assert_response :success

    get edit_address_path(@address)
    assert_response :success

    patch address_path(@address), params: { address: { city: "Jakarta" } }
    assert_redirected_to address_path(@address)
    assert_equal "Jakarta", @address.reload.city
  end

  test "destroy removes my address" do
    sign_in_as @user

    assert_difference "Address.count", -1 do
      delete address_path(@address)
    end

    assert_redirected_to addresses_path
  end

  # Someone else's address: 404, and nothing changes.
  test "I cannot see, change or delete someone else's address" do
    sign_in_as @user

    get address_path(@others_address)
    assert_response :not_found

    patch address_path(@others_address), params: { address: { city: "Jakarta" } }
    assert_response :not_found
    assert_equal "Bandung", @others_address.reload.city

    assert_no_difference "Address.count" do
      delete address_path(@others_address)
    end
    assert_response :not_found
  end
end
