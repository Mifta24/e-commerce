require "test_helper"

# Every action the system can write must also have a readable label, or the admin page would break
# the day someone adds a new action to AuditLog::ACTIONS and forgets the label.
class AuditLogsHelperTest < ActionView::TestCase
  include ApplicationHelper # audit_detail_lines uses rupiah

  test "every action in AuditLog::ACTIONS has a label" do
    AuditLog::ACTIONS.each do |action|
      assert audit_action_label(action).present?, "no label for #{action}"
    end
  end

  test "every kind of object in AuditLog::OBJECT_TYPES has a label" do
    AuditLog::OBJECT_TYPES.each do |type|
      assert audit_object_label(type).present?, "no label for #{type}"
    end
  end

  test "an unknown kind of object raises instead of showing a blank option" do
    assert_raises(KeyError) { audit_object_label("Hacker") }
  end

  test "details are shown as plain labelled lines, only for known keys" do
    log = AuditLog.new(details: { "amount" => 10_000, "courier" => "JNE", "tracking_number" => "JNE123",
                                  "secret_thing" => "do not show", "reason" => "" })

    assert_equal [ "Nominal Rp10.000", "Kurir: JNE", "Resi: JNE123" ], audit_detail_lines(log)
  end

  test "a flagged payment shows the amount it should have been and the amount that arrived" do
    log = AuditLog.new(details: { "amount" => 10_000, "received" => 10_001 })

    assert_equal [ "Nominal Rp10.000", "Diterima dari gateway: Rp10.001" ], audit_detail_lines(log)
  end

  test "an unknown action raises instead of showing a blank cell" do
    assert_raises(KeyError) { audit_action_label("hapus.semua") }
  end
end
