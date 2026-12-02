class AddInvoiceNumberToOrders < ActiveRecord::Migration[8.1]
  def up
    add_column :orders, :invoice_number, :string
    add_index :orders, :invoice_number, unique: true

    # Isi untuk pesanan lama yang sudah pernah dibayar (status paid/shipped/completed, atau canceled tapi
    # punya pembayaran confirmed). Tanggalnya diambil dari waktu pembayaran dikonfirmasi, dalam zona Jakarta.
    execute <<~SQL
      UPDATE orders
      SET invoice_number = 'INV/' ||
        to_char(
          COALESCE(
            (SELECT MIN(COALESCE(p.paid_at, p.reviewed_at)) FROM payments p WHERE p.order_id = orders.id AND p.status = 1),
            orders.created_at
          ) AT TIME ZONE 'UTC' AT TIME ZONE 'Asia/Jakarta',
          'YYYYMMDD'
        ) || '/' || lpad(orders.id::text, 6, '0')
      WHERE orders.status IN (1, 2, 3)
         OR EXISTS (SELECT 1 FROM payments p WHERE p.order_id = orders.id AND p.status = 1)
    SQL
  end

  def down
    remove_index :orders, :invoice_number
    remove_column :orders, :invoice_number
  end
end
