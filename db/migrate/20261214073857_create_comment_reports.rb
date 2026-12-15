class CreateCommentReports < ActiveRecord::Migration[8.1]
  def change
    create_table :comment_reports do |t|
      t.references :user, null: false, foreign_key: true
      t.references :comment, null: false, foreign_key: true
      t.integer :reason, null: false
      t.string :note, limit: 300
      t.integer :status, null: false, default: 0

      t.timestamps
    end
    # A user can report a comment only once; the status index is for filtering reports by user_id and comment_id also status.
    add_index :comment_reports, [ :user_id, :comment_id ], unique: true
    add_index :comment_reports, [ :comment_id, :status ]
  end
end
