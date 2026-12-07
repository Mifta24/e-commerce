module RatingsHelper

  # mask a name
  def mask_name(name)
    name = name.to_s.strip
    # take the first letter if the name has <= 2 letters, the first 2 letters if it has more. Append "***".
    prefix = name.length <= 2 ? name[0,1] : name[0,2]
    "#{prefix}***"
  end

 # star_rating(4) => "★★★★☆"; nil is treated as 0
  def star_rating(value)
    # to_i converts the given value to an integer; nil becomes 0.
    n = value.to_i.clamp(0, 5) # nil is treated as 0, clamped to 0..5
    # "★" * n + "☆" * (5 - n) builds the visual representation of the star rating.
    # "★" * n + "☆" * (5 - n) => "★★★★☆"
    "★" * n + "☆" * (5 - n)
  end
end