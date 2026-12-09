# Helpers for email views only (wired in ApplicationMailer with `helper :mailer`).
#
# Email clients (Gmail, Outlook) strip <style> blocks and external CSS, so every style
# here is written inline in a `style=""` attribute. The colors live in one place (COLORS)
# so all emails look the same.
module MailerHelper
  COLORS = {
    brand:   "#0d6efd",
    text:    "#212529",
    muted:   "#6c757d",
    border:  "#dee2e6",
    soft:    "#f8f9fa",
    success: "#198754",
    danger:  "#dc3545",
    warning: "#b8860b"
  }.freeze

  # Emails are read in Indonesian, so dates use the :id locale,
  # e.g. "Rabu, 9 Desember 2026 pukul 14:46 WIB".
  def email_date(time)
    l(time, format: :long, locale: :id)
  end

  # A big clickable button. It is a styled <a>, not a <button>: emails have no forms or JavaScript.
  def email_button(label, url, color: COLORS[:brand])
    link_to label, url, style: "display:inline-block;padding:12px 24px;background:#{color};color:#ffffff;" \
                               "text-decoration:none;border-radius:6px;font-weight:bold;"
  end

  # A colored label above the greeting that says at a glance what happened ("Pembayaran diterima").
  # tone is one of the COLORS keys: :success, :danger, :warning or :brand.
  def email_badge(text, tone: :brand)
    tag.span text, style: "display:inline-block;padding:4px 10px;border-radius:999px;font-size:12px;" \
                          "font-weight:bold;color:#ffffff;background:#{COLORS.fetch(tone)};"
  end
end
