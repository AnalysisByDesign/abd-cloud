# -----------------------------------------------------------------------------
# WAF logs straight to S3
# -----------------------------------------------------------------------------
# WAF delivers to an S3 bucket only when its name starts with aws-waf-logs-. The
# bucket and its policy (delivery.logs.amazonaws.com) are managed by storage/object
# with the waf-log-delivery.tpl.json policy, so WAF has no need to rewrite the policy.
# Logs land at AWSLogs/<account>/WAFLogs/<region>/<web_acl_name>/YYYY/MM/DD/HH/mm/,
# gzipped, in 5 minute files. Cookie and Authorization headers are redacted.

resource "aws_wafv2_web_acl_logging_configuration" "this" {
  resource_arn            = aws_wafv2_web_acl.this.arn
  log_destination_configs = ["arn:aws:s3:::${var.log_bucket}"]

  dynamic "redacted_fields" {
    for_each = var.redacted_headers
    content {
      single_header {
        name = redacted_fields.value
      }
    }
  }
}
