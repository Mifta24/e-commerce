# Page number display settings (kaminari).
# Example with 20 pages while on page 10:  1 … 8 9 [10] 11 12 … 20
Kaminari.configure do |config|
  config.window       = 2  # number of page links on the left and right of the current page
  config.outer_window = 1  # number of page links always shown at the start and end
end
