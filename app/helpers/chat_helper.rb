module ChatHelper
  # Context label: a link for a product, text for an order, a notice if it has been deleted
  def context_label(context)
    case context
    when Product then link_to(context.name, product_path(context))
    when Order then "Pesanan #{context.invoice_number || "##{context.id}"}"
    else "Produk/Pesanan sudah tidak tersedia"
    end
  end

  def unread_chat_count(user)
    return 0 unless user.present?
      Message.unread_for(user).count
  end
end
