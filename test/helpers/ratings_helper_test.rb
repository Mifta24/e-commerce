require "test_helper"

class RatingsHelperTest < ActionView::TestCase
  test "star_rating fills stars up to the value" do
    assert_equal "★★★★☆", star_rating(4)
    assert_equal "★★★★★", star_rating(5)
  end

  test "star_rating treats nil as zero and clamps out-of-range values" do
    assert_equal "☆☆☆☆☆", star_rating(nil)
    assert_equal "☆☆☆☆☆", star_rating(-3)
    assert_equal "★★★★★", star_rating(9)
  end

  test "mask_name keeps two letters of longer names" do
    assert_equal "Bu***", mask_name("Budi")
    assert_equal "Bu***", mask_name("  Budi Santoso ")
  end

  test "mask_name keeps one letter of very short names" do
    assert_equal "A***", mask_name("Al")
    assert_equal "A***", mask_name("A")
  end

  test "mask_name does not fail on nil" do
    assert_equal "***", mask_name(nil)
  end
end
