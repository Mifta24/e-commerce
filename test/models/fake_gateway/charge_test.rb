require "test_helper"

class FakeGateway::ChargeTest < ActiveSupport::TestCase
  test "external_id is filled in automatically with the ch_ prefix" do
    charge = FakeGateway::Charge.create!(amount: 10_000)

    assert_match(/\Ach_[0-9a-f]{16}\z/, charge.external_id)
    assert charge.unpaid?
  end

  test "pay! turns unpaid into paid, and a second call returns false" do
    charge = FakeGateway::Charge.create!(amount: 10_000)

    assert_equal true, charge.pay!
    assert charge.reload.paid?
    assert_equal false, charge.pay!
  end

  test "fail! and expire! only apply to unpaid charges" do
    failed_charge = FakeGateway::Charge.create!(amount: 10_000)
    assert_equal true, failed_charge.fail!
    assert failed_charge.reload.failed?
    assert_equal false, failed_charge.fail!

    expired_charge = FakeGateway::Charge.create!(amount: 10_000)
    assert_equal true, expired_charge.expire!
    assert expired_charge.reload.expired?

    paid_charge = FakeGateway::Charge.create!(amount: 10_000)
    paid_charge.pay!
    assert_equal false, paid_charge.fail!
    assert_equal false, paid_charge.expire!
    assert paid_charge.reload.paid?
  end

  test "a failed charge can no longer be paid" do
    charge = FakeGateway::Charge.create!(amount: 10_000)
    charge.fail!

    assert_equal false, charge.pay!
  end

  test "cancel! only applies to unpaid charges" do
    unpaid = FakeGateway::Charge.create!(amount: 10_000)
    assert_equal true, unpaid.cancel!
    assert unpaid.reload.canceled?
    assert_equal false, unpaid.cancel!

    paid_charge = FakeGateway::Charge.create!(amount: 10_000)
    paid_charge.pay!
    assert_equal false, paid_charge.cancel!
    assert paid_charge.reload.paid?
  end

  test "a canceled charge cannot be paid" do
    charge = FakeGateway::Charge.create!(amount: 10_000)
    charge.cancel!

    assert_equal false, charge.pay!
  end
end
