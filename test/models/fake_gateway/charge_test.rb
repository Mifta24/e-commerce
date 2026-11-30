require "test_helper"

class FakeGateway::ChargeTest < ActiveSupport::TestCase
  test "external_id terisi otomatis dengan awalan ch_" do
    charge = FakeGateway::Charge.create!(amount: 10_000)

    assert_match(/\Ach_[0-9a-f]{16}\z/, charge.external_id)
    assert charge.unpaid?
  end

  test "pay! mengubah unpaid jadi paid, panggilan kedua mengembalikan false" do
    charge = FakeGateway::Charge.create!(amount: 10_000)

    assert_equal true, charge.pay!
    assert charge.reload.paid?
    assert_equal false, charge.pay!
  end
end
