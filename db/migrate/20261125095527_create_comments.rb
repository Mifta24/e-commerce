class CreateComments < ActiveRecord::Migration[8.1]
  def change
    create_table :comments do |t|
      t.references :user, null: false, foreign_key: true
      t.references :product, null: false, foreign_key: true
      # association linking a comment to its parent comment. Each comment can have one parent comment, and if the parent is deleted,
      # the related comments are kept but their parent_id column is set to null.
      t.references :parent, foreign_key: { to_table: :comments }
      t.text :body, null: false
      t.integer :status, null: false, default: 0

      t.timestamps
    end
      add_index :comments, [ :product_id, :status ]
  end
end
