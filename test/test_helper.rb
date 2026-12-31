ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "test_helpers/session_test_helper"
require_relative "test_helpers/order_test_helper"
require_relative "test_helpers/photo_test_helper"
require_relative "test_helpers/web_push_test_helper"
require_relative "test_helpers/query_count_test_helper"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)
    include OrderTestHelper
    include PhotoTestHelper
    include WebPushTestHelper
    include QueryCountTestHelper
    # `fixtures :all` is disabled: the default scaffold fixtures are outdated (duplicate cart tokens, users without a name).
    # Tests create their own data in setup.

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    # fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end
