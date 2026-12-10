class NotificationSettingsController < ApplicationController
  def show
  end

  # Updates the user's notification preferences based on the selected push kinds. It checks which kinds are enabled and updates the corresponding NotificationPreference records for the current user. If a preference does not exist for a kind, it creates a new record with the appropriate push_enabled value. The method uses a transaction to ensure that all updates are applied atomically. After updating, it redirects back to the notification settings page with a success notice.
  def update
    checked = Array(params[:push_kinds]) & NotificationPreference::KINDS

    NotificationPreference.transaction do
      NotificationPreference::KINDS.each do |kind|
        preference = current_user.notification_preferences.find_or_initialize_by(kind: kind)
        preference.update!(push_enabled: checked.include?(kind))
      end
    end

    redirect_to notification_settings_path, notice: "Pengaturan notifikasi disimpan."
  end
end
