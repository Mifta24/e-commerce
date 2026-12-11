class AddRatingScoreToProducts < ActiveRecord::Migration[8.1]
  def change
    # weighted score for "Rating tertinggi": every product gets 5 imaginary ratings of 3 stars.
    # NULL without ratings so those products sort last. Changing 5 or 3 needs a new migration.
    add_column :products, :rating_score, :virtual, type: :decimal, stored: true, as: <<~SQL
      CASE WHEN ratings_count = 0 THEN NULL
           ELSE (ratings_stars_sum + 15.0) / (ratings_count + 5)
      END
    SQL
    add_index :products, :rating_score
  end
end
