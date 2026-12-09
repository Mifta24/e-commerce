# Sidekiq's own retry, on top of Active Job's retry_on: 3 instead of the default 25 (~3 weeks).
# After that the job goes to the Dead tab in /sidekiq.
Sidekiq.default_job_options = { "retry" => 3 }

# Configure Sidekiq server to use Redis URL from environment variable or default to localhost
Sidekiq.configure_server do |config|
  config.redis = { url: ENV.fetch("SIDEKIQ_REDIS_URL", "redis://localhost:6379/2") }
  # Load Sidekiq cron jobs from config/schedule.yml if in production environment
  if Rails.env.production?
    schedule_file = Rails.root.join("config/schedule.yml")
    Sidekiq::Cron::Job.load_from_hash!(YAML.load_file(schedule_file))
  end
end
# Configure Sidekiq client to use the same Redis URL as the server
Sidekiq.configure_client do |config|
  config.redis = { url: ENV.fetch("SIDEKIQ_REDIS_URL", "redis://localhost:6379/2") }
end
