class Session < ApplicationRecord
  belongs_to :user

  # Disconnect the user from ActionCable when the session is destroyed.
  after_destroy_commit :disconnect_cable, if: -> { user.present? }
  private
  def disconnect_cable
   ActionCable.server.remote_connections.where(current_user: user).disconnect

  rescue => e
     Rails.logger.error("Failed to disconnect ActionCable for user #{user.id}: #{e.message}")
  end
end
