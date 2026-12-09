# README

This README would normally document whatever steps are necessary to get the
application up and running.

Things you may want to cover:

* Ruby version

* System dependencies

* Configuration

* Database creation

* Database initialization

* How to run the test suite

* Services (job queues, cache servers, search engines, etc.)

* Deployment instructions

* ...

<!-- worker -->
Terminal 1: bundle exec sidekiq -C config/sidekiq.yml
<!-- server -->
Terminal 2: bin/rails server
<!-- bin/rails runner 'FakeGateway::DeliverWebhookJob.perform_now(1, "payment.paid")' -->

<!-- Implement seo -->