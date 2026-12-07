require "test_helper"

class RecurringConfigTest < ActiveSupport::TestCase
  test "auto-completion of shipped orders is scheduled hourly in production" do
    entries = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production").values
                .select { |task| task["class"] == "AutoCompleteShippedOrdersJob" }

    assert_equal 1, entries.size
    assert_equal "every hour", entries.first["schedule"]
  end

  test "return request expiry is scheduled hourly in production" do
    entries = YAML.load_file(Rails.root.join("config/recurring.yml")).fetch("production").values
                .select { |task| task["class"] == "ExpireReturnRequestsJob" }

    assert_equal 1, entries.size
    assert_equal "every hour", entries.first["schedule"]
  end
end
