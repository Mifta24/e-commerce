class AddStarsCheckToRatings < ActiveRecord::Migration[8.1]
  def change
    # Add a check constraint to ensure that the stars column in the ratings table is between 1 and 5.
    add_check_constraint :ratings, 'stars BETWEEN 1 AND 5', name: 'ratings_stars_between_1_and_5'
  end
end
