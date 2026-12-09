require "test_helper"

# Task 4: the notification list (/notifications), "mark as read" and the bell in the navbar.
#
# The security rule for this whole controller: a user can only ever see or change THEIR OWN
# notifications. The controller always starts from Current.user.notifications, so a notification
# of someone else is simply "not found" (404), exactly like OrdersController does with orders.
class NotificationsControllerTest < ActionDispatch::IntegrationTest
  # One notification in the list (id="notification_12"). The navbar bell is also id="notification_bell",
  # so it is excluded, otherwise every page would count one extra "notification".
  ITEM = "[id^=notification_]:not(#notification_bell)".freeze

  setup do
    @user    = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @other   = User.create!(name: "Sari", email_address: "sari@example.com", password: "password")
    @admin   = User.create!(name: "Admin", email_address: "admin@example.com", password: "password", role: :admin)
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 50)
    @order   = create_order(user: @user, product: @product, status: :pending)
  end

  def notify(user, kind, record, **attrs)
    Notification.create!(user: user, kind: kind, notifiable: record, **attrs)
  end

  # --- login required ---------------------------------------------------------

  test "a guest is sent to the login page" do
    get notifications_path
    assert_redirected_to new_session_path

    notification = notify(@user, "order_created", @order)
    patch read_notification_path(notification)
    assert_redirected_to new_session_path
    assert_nil notification.reload.read_at
  end

  # --- index ------------------------------------------------------------------

  # Each notification is rendered with dom_id, e.g. <div id="notification_12">, so the test can find it.
  test "index lists only my own notifications" do
    mine   = notify(@user, "order_created", @order)
    theirs = notify(@other, "order_created", create_order(user: @other, product: @product, status: :pending))
    sign_in_as @user

    get notifications_path

    assert_response :success
    assert_select "##{ActionView::RecordIdentifier.dom_id(mine)}"
    assert_select "##{ActionView::RecordIdentifier.dom_id(theirs)}", count: 0
  end

  test "index shows the newest notification first" do
    older = notify(@user, "order_created", @order, created_at: 2.days.ago)
    newer = notify(@user, "order_shipped", @order, created_at: 1.hour.ago)
    sign_in_as @user

    get notifications_path

    ids = css_select(ITEM).map { |element| element["id"] }
    assert_operator ids.index("notification_#{newer.id}"), :<, ids.index("notification_#{older.id}")
  end

  # Kaminari, 20 per page (same as the admin order list). 21 notifications -> 20 on page 1, 1 on page 2.
  # (Each notification needs a different (kind, record) because of the unique index, so we use
  #  11 orders x 2 kinds and keep 21 of them.)
  test "index is paginated 20 per page" do
    orders = Array.new(11) { create_order(user: @user, product: @product, status: :pending) }
    orders.product(%w[order_created order_shipped]).first(21).each { |order, kind| notify(@user, kind, order) }
    sign_in_as @user

    get notifications_path
    assert_select ITEM, count: 20

    get notifications_path(page: 2)
    assert_select ITEM, count: 1
  end

  # Reading happens with PATCH (it changes data), so every item is a small form (button_to).
  test "each notification has a mark-as-read form and the page has a mark-all-read form" do
    notification = notify(@user, "order_created", @order)
    sign_in_as @user

    get notifications_path

    assert_select "form[action=?]", read_notification_path(notification)
    assert_select "form[action=?]", read_all_notifications_path
  end

  test "index shows an empty state when there are no notifications" do
    sign_in_as @user

    get notifications_path

    assert_response :success
    assert_select ITEM, count: 0
    assert_match "Belum ada notifikasi", response.body
  end

  # --- read -------------------------------------------------------------------

  # Clicking a notification marks it read AND takes the user to the thing it is about.
  test "read marks the notification as read and opens the order" do
    notification = notify(@user, "order_created", @order)
    sign_in_as @user

    patch read_notification_path(notification)

    assert notification.reload.read?
    assert_redirected_to order_path(@order)
  end

  # For an admin the destination is the admin page of the order.
  test "read sends an admin to the admin order page" do
    payment = @order.payments.create!(channel: :manual, status: :submitted, amount: @order.total,
                                      sender_name: "Budi", sender_bank: "BCA",
                                      proof: { io: StringIO.new("x"), filename: "a.png", content_type: "image/png" })
    notification = notify(@admin, "payment_submitted", payment)
    sign_in_as @admin

    patch read_notification_path(notification)

    assert notification.reload.read?
    assert_redirected_to admin_order_path(@order)
  end

  # Review Focus 3. User B guesses the id of user A's notification. B must get 404 (not 403:
  # we do not even confirm that the id exists) and A's notification must stay unread.
  test "reading someone else's notification is a 404 and changes nothing" do
    theirs = notify(@other, "order_created", create_order(user: @other, product: @product, status: :pending))
    sign_in_as @user

    patch read_notification_path(theirs)

    assert_response :not_found
    assert_nil theirs.reload.read_at
  end

  # --- read_all ---------------------------------------------------------------

  test "read_all marks all my notifications as read and leaves other users alone" do
    mine_a = notify(@user, "order_created", @order)
    mine_b = notify(@user, "order_shipped", @order)
    theirs = notify(@other, "order_created", create_order(user: @other, product: @product, status: :pending))
    sign_in_as @user

    patch read_all_notifications_path

    assert_redirected_to notifications_path
    assert mine_a.reload.read?
    assert mine_b.reload.read?
    assert_nil theirs.reload.read_at
  end

  # A notification that was read earlier keeps its original read time.
  test "read_all does not move the read time of notifications that were already read" do
    already_read = notify(@user, "order_created", @order, read_at: 3.days.ago)
    sign_in_as @user

    patch read_all_notifications_path

    assert_in_delta 3.days.ago, already_read.reload.read_at, 1.minute
  end

  # --- destroy ----------------------------------------------------------------

  # Deleting is DELETE (it changes data), so every item has its own small form with a trash button.
  test "each notification has a delete form and the page has a delete-read form" do
    notification = notify(@user, "order_created", @order)
    sign_in_as @user

    get notifications_path

    assert_select "form[action=?] input[name=_method][value=delete]", notification_path(notification)
    assert_select "form[action=?]", destroy_read_notifications_path
  end

  test "destroy deletes my notification and goes back to the list" do
    notification = notify(@user, "order_created", @order)
    sign_in_as @user

    assert_difference -> { @user.notifications.count }, -1 do
      delete notification_path(notification)
    end

    assert_redirected_to notifications_path
    assert_response :see_other # what Turbo expects after a DELETE
  end

  test "deleting someone else's notification is a 404 and deletes nothing" do
    theirs = notify(@other, "order_created", create_order(user: @other, product: @product, status: :pending))
    sign_in_as @user

    assert_no_difference -> { Notification.count } do
      delete notification_path(theirs)
    end

    assert_response :not_found
  end

  test "a guest cannot delete" do
    notification = notify(@user, "order_created", @order)

    assert_no_difference -> { Notification.count } do
      delete notification_path(notification)
    end

    assert_redirected_to new_session_path
  end

  # The bulk delete: only what I already read, only mine.
  test "destroy_read deletes my read notifications and keeps unread ones and other users' ones" do
    read_one   = notify(@user, "order_created", @order, read_at: Time.current)
    unread_one = notify(@user, "order_shipped", @order)
    other_read = notify(@other, "order_created", create_order(user: @other, product: @product, status: :pending),
                        read_at: Time.current)
    sign_in_as @user

    delete destroy_read_notifications_path

    assert_redirected_to notifications_path
    assert_not Notification.exists?(read_one.id)
    assert Notification.exists?(unread_one.id), "an unread notification must survive"
    assert Notification.exists?(other_read.id), "another user's notification must survive"
  end

  # The bell badge counts unread ones, so deleting an unread notification lowers it on the next page.
  test "the bell badge goes down after deleting an unread notification" do
    first  = notify(@user, "order_created", @order)
    notify(@user, "order_shipped", @order)
    sign_in_as @user

    delete notification_path(first)
    follow_redirect!

    assert_select "#notification_bell .badge", text: "1"
  end

  # --- the bell in the navbar -------------------------------------------------

  # The badge shows the number of UNREAD notifications.
  test "the navbar bell shows my unread count" do
    notify(@user, "order_created", @order)
    notify(@user, "order_shipped", @order)
    notify(@user, "payment_confirmed", @order.payments.create!(channel: :gateway, status: :confirmed, amount: @order.total,
                                                               external_id: "ch_x", paid_at: Time.current),
           read_at: Time.current)
    notify(@other, "order_created", create_order(user: @other, product: @product, status: :pending))
    sign_in_as @user

    get orders_path

    assert_select "#notification_bell a[href=?]", notifications_path
    assert_select "#notification_bell .badge", text: "2"
  end

  test "the bell has no badge when everything is read" do
    notify(@user, "order_created", @order, read_at: Time.current)
    sign_in_as @user

    get orders_path

    assert_select "#notification_bell"
    assert_select "#notification_bell .badge", count: 0
  end

  # The page subscribes to the user's own stream. The stream name is SIGNED by the server
  # (like a signed cookie), so a user cannot edit the HTML and subscribe to another user's stream.
  test "the navbar subscribes to my own signed notification stream" do
    sign_in_as @user

    get orders_path

    assert_select "turbo-cable-stream-source[signed-stream-name=?]",
                  Turbo::StreamsChannel.signed_stream_name([ @user, :notifications ])
  end

  test "a guest sees no bell and no stream" do
    get root_path

    assert_select "#notification_bell", count: 0
    assert_select "turbo-cable-stream-source", count: 0
  end
end
