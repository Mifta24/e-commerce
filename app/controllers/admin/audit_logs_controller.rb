# The audit log is read-only: there is deliberately no new/edit/update/destroy here (nor in the routes).
class Admin::AuditLogsController < Admin::BaseController
  def index
    read_filters

    @audit_logs = AuditLog.includes(:actor).order(created_at: :desc, id: :desc)
    @audit_logs = @audit_logs.where(action: @selected_action) if @selected_action
    @audit_logs = @audit_logs.for_object(@object_type, @object_number) if @object_type
    @audit_logs = @audit_logs.by_actor(@actor_query) if @actor_query
    @audit_logs = @audit_logs.created_from(@from) if @from
    @audit_logs = @audit_logs.created_to(@to) if @to
    @audit_logs = @audit_logs.page(params[:page]).per(25)
  end

  private

  # Every filter value comes from the URL, so each one is turned into a safe value or nil (= ignored).
  # Nothing from params is ever put into SQL as text.
  def read_filters
    @selected_action = params[:aksi] if AuditLog::ACTIONS.include?(params[:aksi])
    @object_type = params[:objek] if AuditLog::OBJECT_TYPES.include?(params[:objek])
    @object_number = positive_integer(params[:nomor])
    @actor_query = params[:pelaku].to_s.strip.presence
    @from = parse_date(params[:dari])
    @to = parse_date(params[:sampai])
  end

  def filtered?
    [ @selected_action, @object_type, @actor_query, @from, @to ].any?
  end
  helper_method :filtered?

  def positive_integer(value)
    number = Integer(value.to_s, 10, exception: false)
    number if number&.positive?
  end

  def parse_date(value)
    return if value.blank?

    Date.iso8601(value.to_s)
  rescue Date::Error
    nil
  end
end
