module AdminHelper
  # A single link in the admin sidebar.
  # active: true when the current page belongs to this section
  # badge: small red number on the right (hidden when 0)
  def admin_nav_link(label, icon, path, active:, badge: 0)
    link_to path, class: "nav-link d-flex align-items-center gap-2 #{'active' if active}" do
      safe_join([
        tag.i(class: "bi bi-#{icon}"),
        tag.span(label),
        (tag.span(badge, class: "badge text-bg-danger ms-auto") if badge > 0)
      ])
    end
  end


  # Confirmation text shown before deleting a category. Products in it are not deleted.
  def category_delete_message(category)
    message = "Yakin hapus kategori #{category.name}?"
    message += " #{category.product_count} produk di dalamnya akan jadi tanpa kategori." if category.product_count > 0
    message
  end
end 