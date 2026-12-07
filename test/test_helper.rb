ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require_relative "test_helpers/session_test_helper"
require_relative "test_helpers/pesanan_test_helper"
require_relative "test_helpers/foto_test_helper"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)
    include PesananTestHelper
    include FotoTestHelper
    # fixtures :all dimatikan: fixture bawaan scaffold usang (token cart kembar, user tanpa name).
    # Tes membuat datanya sendiri di setup.

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    # fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end
