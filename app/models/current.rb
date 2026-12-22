class Current < ActiveSupport::CurrentAttributes
  attribute :session
  attribute :ip_address
  delegate :user, to: :session, allow_nil: true
end
