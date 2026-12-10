require "test_helper"

# config/schedule.yml is read by sidekiq-cron when the Sidekiq worker starts (every environment).
# A typo there would not crash anything: the job would just silently never run.
# These tests catch that early, without starting Sidekiq or touching Redis.
#
# Replaces test/config/recurring_config_test.rb, which tested the old Solid Queue file (recurring.yml).
class ScheduleConfigTest < ActiveSupport::TestCase
  SCHEDULE_FILE = Rails.root.join("config/schedule.yml")

  # { "expire_unpaid_orders" => { "class" => "...", "cron" => "...", ... }, ... }
  def schedule
    YAML.load_file(SCHEDULE_FILE)
  end

  # Finds the single entry for a job class, so each test reads like the requirement it checks.
  def entry_for(job_class)
    entries = schedule.values.select { |entry| entry["class"] == job_class }
    assert_equal 1, entries.size, "#{job_class} should be scheduled exactly once"
    entries.first
  end

  # --- the whole file -------------------------------------------------------

  test "every entry points to an existing Active Job class" do
    schedule.each do |name, entry|
      # constantize turns the text "ExpireUnpaidOrdersJob" into the real class; it raises if it does not exist
      job_class = entry.fetch("class").constantize

      assert job_class < ApplicationJob, "#{name}: #{job_class} is not an ApplicationJob"
      # our jobs are Active Job classes, not plain Sidekiq jobs, so sidekiq-cron must enqueue them the Active Job way
      assert_equal true, entry["active_job"], "#{name}: needs `active_job: true`"
    end
  end

  # Fugit is the cron parser sidekiq-cron uses internally. If Fugit cannot read it, neither can sidekiq-cron.
  test "every cron expression is valid" do
    schedule.each do |name, entry|
      assert Fugit.parse_cron(entry.fetch("cron")), "#{name}: invalid cron #{entry['cron'].inspect}"
    end
  end

  # --- the same timing as the old recurring.yml ----------------------------

  test "unpaid orders are expired every 15 minutes" do
    assert_equal "*/15 * * * *", entry_for("ExpireUnpaidOrdersJob")["cron"]
  end

  test "shipped orders are auto-completed every hour" do
    assert_equal "0 * * * *", entry_for("AutoCompleteShippedOrdersJob")["cron"]
  end

  test "return requests are expired every hour" do
    assert_equal "0 * * * *", entry_for("ExpireReturnRequestsJob")["cron"]
  end

  # Task 7. Every 15 minutes: the reminder window is 2 hours wide, so every order gets several chances.
  test "unpaid order reminders are sent every 15 minutes" do
    assert_equal "*/15 * * * *", entry_for("SendUnpaidRemindersJob")["cron"]
  end

  # Solid Queue needed a cleanup task for finished jobs; Sidekiq does not keep finished jobs, so it must not come back.
  test "no Solid Queue leftovers" do
    assert_not_includes File.read(SCHEDULE_FILE), "SolidQueue"
  end
end
