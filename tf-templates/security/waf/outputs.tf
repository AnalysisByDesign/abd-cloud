output "web_acl_arn" {
  description = "ARN of the web ACL"
  value       = aws_wafv2_web_acl.this.arn
}

output "web_acl_capacity" {
  description = "WCUs the web ACL uses. Above 1500, the per-request price steps up"
  value       = aws_wafv2_web_acl.this.capacity
}

output "associated_alb_arn" {
  description = "ARN of the load balancer the web ACL protects"
  value       = data.aws_lb.this.arn
}

output "blocked_ip_set_arn" {
  description = "ARN of the IP set of always-blocked addresses"
  value       = aws_wafv2_ip_set.blocked.arn
}

output "log_location" {
  description = "Where the WAF logs land"
  value       = "s3://${var.log_bucket}/AWSLogs/${var.acct_target}/WAFLogs/${var.target_region}/${var.web_acl_name}/"
}
