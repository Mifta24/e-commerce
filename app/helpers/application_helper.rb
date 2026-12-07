module ApplicationHelper
  # Formats a price in Rupiah, e.g.: 42000 => "Rp42.000"
  def rupiah(amount)
    "Rp#{number_with_delimiter(amount, delimiter: '.')}"
  end

  # A pastel tone that is stable per record (based on its id), used as the background of placeholder images.
  def tone_for(record)
    %w[pink yellow lilac][record.id.to_i % 3]
  end
end
