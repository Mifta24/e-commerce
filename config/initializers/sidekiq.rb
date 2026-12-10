# Sidekiq's own retry, on top of Active Job's retry_on: 3 instead of the default 25 (~3 weeks).
# After that the job goes to the Dead tab in /sidekiq.
Sidekiq.default_job_options = { "retry" => 3 }

# Configure Sidekiq server to use Redis URL from environment variable or default to localhost
Sidekiq.configure_server do |config|
  config.redis = { url: ENV.fetch("SIDEKIQ_REDIS_URL", "redis://localhost:6379/2") }
  # No code needed for the cron jobs: sidekiq-cron reads config/schedule.yml by itself when the
  # Sidekiq worker starts, in every environment (development too). Jobs removed from the file are
  # also removed from Redis on the next restart, so the file is the single source of truth.
end
# Configure Sidekiq client to use the same Redis URL as the server
Sidekiq.configure_client do |config|
  config.redis = { url: ENV.fetch("SIDEKIQ_REDIS_URL", "redis://localhost:6379/2") }
end
