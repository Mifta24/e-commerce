# Mail jobs (deliver_later) use ActionMailer::MailDeliveryJob, which does NOT inherit from
# ApplicationJob, so its retry policy is set here.
ActiveSupport.on_load(:action_mailer) do
  # Temporary: the mail server is down or slow. Wait longer each time (polynomially_longer), 5 attempts.
  ActionMailer::MailDeliveryJob.retry_on Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNREFUSED,
                                         Net::SMTPServerBusy, wait: :polynomially_longer, attempts: 5
  # Permanent: the order/payment was deleted before the email was sent.
  ActionMailer::MailDeliveryJob.discard_on ActiveJob::DeserializationError
end