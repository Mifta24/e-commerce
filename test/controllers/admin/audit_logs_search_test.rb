require "test_helper"

# The search form on /admin/audit_logs: object (kind + number), who did it, from/to date, on top of the action filter.
class Admin::AuditLogsSearchTest < ActionDispatch::IntegrationTest
  setup do
    @rina    = User.create!(name: "Rina Admin", email_address: "rina@toko.test", password: "password", role: :admin)
    @dedi    = User.create!(name: "Dedi Staf", email_address: "dedi@gudang.test", password: "password", role: :admin)
    @buyer   = User.create!(name: "Budi", email_address: "budi@example.com", password: "password")
    @product = Product.create!(name: "Produk A", price: 10_000, stock: 3)
    @order   = create_order(user: @buyer, product: @product, status: :pending)
    @other   = create_order(user: @buyer, product: @product, status: :pending)
    @pay_a   = @order.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_a")
    @pay_b   = @other.payments.create!(channel: :gateway, status: :waiting, amount: 10_000, external_id: "ch_b")
    sign_in_as @rina
  end

  def log!(action, auditable, details = {}, as: nil, at: nil)
    write = -> {
      Current.session = as&.sessions&.create!
      AuditLog.record!(action, auditable, details)
    }
    at ? travel_to(at, &write) : write.call
  ensure
    Current.reset
    Current.session = nil
  end

  # sign_in_as sets Current.session for the test; the helper above must not leave the requests signed out
  def search(**params)
    get admin_audit_logs_path, params: params
    assert_response :success
  end

  # ---- object: a kind (Pesanan, Produk...) and, optionally, its number ----

  test "searching an order shows what happened to it, including its payments" do
    log!("order.shipped", @order, { "order_id" => @order.id })
    log!("payment.confirmed", @pay_a, { "order_id" => @order.id }, as: @dedi)
    log!("payment.confirmed", @pay_b, { "order_id" => @other.id }, as: @dedi)

    search(objek: "Order", nomor: @order.id)

    assert_select "tbody tr", 2
    assert_select "tbody tr a[href=?]", admin_order_path(@other), count: 0
  end

  test "searching a kind and a number shows only that object" do
    other_product = Product.create!(name: "Produk B", price: 1000, stock: 1)
    log!("product.updated", @product, as: @dedi)
    log!("product.updated", other_product, as: @dedi)
    log!("payment.confirmed", @pay_a, { "order_id" => @order.id }, as: @dedi)

    search(objek: "Product", nomor: @product.id)

    assert_select "tbody tr", 1
    assert_select "tbody tr", text: /Product ##{@product.id}/
  end

  test "searching only a kind shows every object of that kind" do
    other_product = Product.create!(name: "Produk B", price: 1000, stock: 1)
    log!("product.updated", @product, as: @dedi)
    log!("product.updated", other_product, as: @dedi)
    log!("payment.confirmed", @pay_a, { "order_id" => @order.id }, as: @dedi)

    search(objek: "Product")

    assert_select "tbody tr", 2
  end

  test "a number without a kind is ignored" do
    log!("product.updated", @product, as: @dedi)
    log!("payment.confirmed", @pay_a, { "order_id" => @order.id }, as: @dedi)

    search(nomor: @product.id)

    assert_select "tbody tr", 2
  end

  test "a kind that is not on the list is ignored instead of failing" do
    log!("payment.confirmed", @pay_a, { "order_id" => @order.id }, as: @dedi)

    search(objek: "Hacker")
    assert_select "tbody tr", 1

    search(objek: "Order'; DROP TABLE audit_logs; --")
    assert_select "tbody tr", 1
    assert_equal 1, AuditLog.count
  end

  test "a number that is not a positive number is ignored, but the kind still applies" do
    log!("product.updated", @product, as: @dedi)
    log!("payment.confirmed", @pay_a, { "order_id" => @order.id }, as: @dedi)

    [ "abc", "0", "-5", "1; DROP TABLE audit_logs" ].each do |nomor|
      search(objek: "Product", nomor: nomor)
      assert_select "tbody tr", 1
    end
    assert_equal 2, AuditLog.count
  end

  # ---- who did it ----

  test "searching by who did it matches part of the name or the email, and never the system" do
    log!("payment.confirmed", @pay_a, as: @dedi)
    log!("payment.settled", @pay_a)   # the system

    search(pelaku: "gudang")
    assert_select "tbody tr", 1
    assert_select "tbody tr", text: /Dedi Staf/

    search(pelaku: "staf")
    assert_select "tbody tr", 1

    search(pelaku: "tidak-ada")
    assert_select "tbody tr", 0
  end

  # ---- dates ----

  test "the date range includes both its first and its last day" do
    log!("payment.confirmed", @pay_a, as: @dedi, at: Time.zone.local(2026, 12, 18, 10))
    log!("payment.rejected", @pay_a, as: @dedi, at: Time.zone.local(2026, 12, 20, 23, 59))
    log!("payment.settled", @pay_a, at: Time.zone.local(2026, 12, 21, 0, 1))

    search(dari: "2026-12-20", sampai: "2026-12-20")
    assert_select "tbody tr", 1
    assert_select "tbody tr", text: /Pembayaran ditolak/

    search(dari: "2026-12-19")
    assert_select "tbody tr", 2

    search(sampai: "2026-12-18")
    assert_select "tbody tr", 1
  end

  test "a date that is not a date is ignored instead of failing" do
    log!("payment.confirmed", @pay_a, as: @dedi)

    search(dari: "kemarin", sampai: "31-31-2026")

    assert_select "tbody tr", 1
  end

  # ---- together, and on the page ----

  test "filters combine" do
    log!("payment.confirmed", @pay_a, { "order_id" => @order.id }, as: @dedi)
    log!("payment.rejected", @pay_a, { "order_id" => @order.id }, as: @dedi)
    log!("payment.confirmed", @pay_b, { "order_id" => @other.id }, as: @dedi)
    log!("payment.confirmed", @pay_a, { "order_id" => @order.id }, as: @rina)

    search(objek: "Order", nomor: @order.id, pelaku: "dedi", aksi: "payment.confirmed")

    assert_select "tbody tr", 1
  end

  test "the form keeps what was typed" do
    search(objek: "Product", nomor: "12", pelaku: "rina", dari: "2026-12-01", sampai: "2026-12-31", aksi: "payment.confirmed")

    assert_select "select[name=objek] option[selected][value=?]", "Product"
    assert_select "input[name=nomor][value=?]", "12"
    assert_select "input[name=pelaku][value=?]", "rina"
    assert_select "input[name=dari][value=?]", "2026-12-01"
    assert_select "input[name=sampai][value=?]", "2026-12-31"
    assert_select "select[name=aksi] option[selected][value=?]", "payment.confirmed"
  end

  test "the filters stay in the page links" do
    26.times { log!("payment.confirmed", @pay_a, as: @dedi) }

    search(pelaku: "dedi")

    assert_select "ul.pagination a[href*=?]", "pelaku=dedi"
  end

  test "when nothing matches the page says so, whichever filter was used" do
    search(pelaku: "tidak-ada")

    assert_select "p", text: /Tidak ada catatan yang cocok/
  end

  test "the object filter also counts as a filter for the empty message" do
    search(objek: "Product", nomor: 999_999)

    assert_select "p", text: /Tidak ada catatan yang cocok/
  end

  test "the search text is shown as text, never as HTML" do
    search(pelaku: "<script>alert(1)</script>")

    assert_select "script", text: /alert/, count: 0
  end
end
