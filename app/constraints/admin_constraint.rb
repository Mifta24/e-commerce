# Guards routes that only admins may see (e.g. the Sidekiq dashboard).
class AdminConstraint
  def self.matches?(request)
    # 1. read the signed cookie that holds the session id (nil for a guest)
    session_id = request.cookie_jar.signed[:session_id]

    # 2. find the session; find_by returns nil when there is none
    session = Session.find_by(id: session_id)

    # 3. true only when a session exists AND its user is an admin.
    #    "&." means "call this only if the left side is not nil", so a guest does not crash.
    session&.user&.admin? || false
  end
end