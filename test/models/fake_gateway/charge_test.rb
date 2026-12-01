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

  test "fail! dan expire! hanya berlaku untuk tagihan unpaid" do
    gagal = FakeGateway::Charge.create!(amount: 10_000)
    assert_equal true, gagal.fail!
    assert gagal.reload.failed?
    assert_equal false, gagal.fail!

    kedaluwarsa = FakeGateway::Charge.create!(amount: 10_000)
    assert_equal true, kedaluwarsa.expire!
    assert kedaluwarsa.reload.expired?

    dibayar = FakeGateway::Charge.create!(amount: 10_000)
    dibayar.pay!
    assert_equal false, dibayar.fail!
    assert_equal false, dibayar.expire!
    assert dibayar.reload.paid?
  end

  test "tagihan yang sudah gagal tidak bisa dibayar lagi" do
    charge = FakeGateway::Charge.create!(amount: 10_000)
    charge.fail!

    assert_equal false, charge.pay!
  end

  test "cancel! hanya berlaku untuk tagihan unpaid" do
    unpaid = FakeGateway::Charge.create!(amount: 10_000)
    assert_equal true, unpaid.cancel!
    assert unpaid.reload.canceled?
    assert_equal false, unpaid.cancel!

    dibayar = FakeGateway::Charge.create!(amount: 10_000)
    dibayar.pay!
    assert_equal false, dibayar.cancel!
    assert dibayar.reload.paid?
  end

  test "tagihan yang dibatalkan tidak bisa dibayar" do
    charge = FakeGateway::Charge.create!(amount: 10_000)
    charge.cancel!

    assert_equal false, charge.pay!
  end
end
