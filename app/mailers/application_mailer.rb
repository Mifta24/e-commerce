class ApplicationMailer < ActionMailer::Base
  # The sender name and address customers see. Set MAILER_FROM in .env for a real address.
  default from: ENV.fetch("MAILER_FROM", "E Commerce <no-reply@example.com>")
  layout "mailer"

  # rupiah() from ApplicationHelper, plus email_button/email_badge/email_date from MailerHelper.
  helper :application, :mailer
end
