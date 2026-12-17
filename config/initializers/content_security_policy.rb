# Be sure to restart your server when you modify this file.

# Define an application-wide content security policy.
# See the Securing Rails Applications Guide for more information:
# https://guides.rubyonrails.org/security.html#content-security-policy-header

Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self
    policy.style_src :self, "https://cdn.jsdelivr.net", "https://fonts.googleapis.com"
    policy.font_src :self, "https://cdn.jsdelivr.net", "https://fonts.gstatic.com"
    policy.img_src :self, :data
    policy.connect_src :self
    policy.worker_src :self
#     # Specify URI for violation reports
#     # policy.report_uri "/csp-violation-report-endpoint"
    policy.object_src :none
    policy.base_uri :self 
    policy.frame_ancestors :none
    policy.script_src :self, "https://cdn.jsdelivr.net"
  end
#
#   # Generate session nonces for permitted importmap, inline scripts, and inline styles.
#   config.content_security_policy_nonce_generator = ->(request) { request.session.id.to_s }
#   config.content_security_policy_nonce_directives = %w(script-src style-src)
#
#   # Automatically add `nonce` to `javascript_tag`, `javascript_include_tag`, and `stylesheet_link_tag`
#   # if the corresponding directives are specified in `content_security_policy_nonce_directives`.
#   # config.content_security_policy_nonce_auto = true
#
#   # Report violations without enforcing the policy.
  config.content_security_policy_report_only = false
  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]
end
