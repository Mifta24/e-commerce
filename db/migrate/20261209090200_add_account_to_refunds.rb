# Where a manual refund is sent: filled in by the customer, read by the admin who transfers the money back.
class AddAccountToRefunds < ActiveRecord::Migration[8.1]
  def change
    add_column :refunds, :account_bank, :string
    add_column :refunds, :account_number, :string
    add_column :refunds, :account_holder, :string
  end
end
