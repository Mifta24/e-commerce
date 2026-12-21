class CreateAuditLogs < ActiveRecord::Migration[8.1]
  def change
    create_table :audit_logs do |t|
      t.references :actor, foreign_key: { to_table: :users, on_delete: :nullify } # null = sistem
      t.string     :action, null: false
      t.references :auditable, polymorphic: true, null: false
      t.jsonb      :details, null: false, default: {}
      t.string     :ip_address
      t.datetime   :created_at, null: false   # tanpa updated_at: baris ini tidak pernah berubah
    end
    add_index :audit_logs, :action
    add_index :audit_logs, :created_at
  end
end