# The audit log is read-only: there is deliberately no new/edit/update/destroy here (nor in the routes).
class Admin::AuditLogsController < Admin::BaseController
  def index
    # The filter value comes from the URL, so only a known action is accepted; anything else is ignored.
    @selected_action = params[:aksi] if AuditLog::ACTIONS.include?(params[:aksi])

    @audit_logs = AuditLog.includes(:actor).order(created_at: :desc, id: :desc)
    @audit_logs = @audit_logs.where(action: @selected_action) if @selected_action
    @audit_logs = @audit_logs.page(params[:page]).per(25)
  end
end
