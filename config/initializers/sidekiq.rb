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
