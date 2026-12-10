class ApplicationMailer < ActionMailer::Base
  # MAILER_FROM in .env holds ONLY the address (e.g. noreply@toko.com). The display name is added here,
  # because a hand-written "Name address" without <> is rejected by SMTP servers (553 not a valid address).
  default from: email_address_with_name(ENV.fetch("MAILER_FROM", "no-reply@example.com"), "E Commerce")
  layout "mailer"

  # rupiah() from ApplicationHelper, plus email_button/email_badge/email_date from MailerHelper.
  helper :application, :mailer
end
