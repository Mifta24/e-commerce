# Test switch of the fake gateway: when true, refunds for this charge are answered with refund.failed.
class AddFailRefundsToFakeGatewayCharges < ActiveRecord::Migration[8.1]
  def change
    add_column :fake_gateway_charges, :fail_refunds, :boolean, default: false, null: false
  end
end
