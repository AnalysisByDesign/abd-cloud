# ============================================================================================
# Regional WAF web ACL on an existing ALB, with logging straight to S3
# ============================================================================================

# Required -----------------------------------------------------------------------------------

variable "web_acl_name" {
  description = "Name of the web ACL. Also names its IP sets and metrics"
  type        = string
}

variable "alb_name" {
  description = "Name of the existing ALB to associate the web ACL with"
  type        = string
}

variable "log_bucket" {
  description = "Existing S3 bucket the WAF logs are delivered to. WAF requires the name to start with aws-waf-logs-"
  type        = string

  validation {
    condition     = startswith(var.log_bucket, "aws-waf-logs-")
    error_message = "log_bucket must start with aws-waf-logs- (a WAF requirement for S3 destinations)."
  }
}

# Mode ---------------------------------------------------------------------------------------

variable "managed_rules_mode" {
  description = "count: AWS managed rule groups only count matches (for tuning). enforce: they block"
  type        = string
  default     = "count"

  validation {
    condition     = contains(["count", "enforce"], var.managed_rules_mode)
    error_message = "managed_rules_mode must be count or enforce."
  }
}

variable "managed_rule_groups" {
  description = "AWS managed rule groups, in evaluation order (priority). mode overrides managed_rules_mode for one group (count or enforce), so groups can move to blocking one at a time. count_rules lists rules inside a group that only ever count, even in enforce mode (false positives)"
  type = list(object({
    name        = string
    priority    = number
    mode        = optional(string)
    count_rules = optional(list(string), [])
  }))
  default = []

  validation {
    condition     = alltrue([for g in var.managed_rule_groups : g.mode == null || contains(["count", "enforce"], coalesce(g.mode, "count"))])
    error_message = "managed_rule_groups[*].mode must be count or enforce, or left unset to use managed_rules_mode."
  }
}

# Your own lists -----------------------------------------------------------------------------

variable "trusted_ips" {
  description = "IPv4 CIDRs allowed straight through, skipping every other rule (e.g. the home office). Empty creates no rule"
  type        = list(string)
  default     = []
}

variable "blocked_ips" {
  description = "IPv4 CIDRs always blocked. The IP set exists even when empty, so addresses can be added later"
  type        = list(string)
  default     = []
}

variable "blocked_countries" {
  description = "ISO 3166-1 alpha-2 country codes always blocked. Empty creates no rule"
  type        = list(string)
  default     = []
}

# xmlrpc.php ---------------------------------------------------------------------------------

variable "xmlrpc_action" {
  description = "What to do with requests for xmlrpc.php that are not allowed Jetpack traffic: block or count"
  type        = string
  default     = "block"

  validation {
    condition     = contains(["block", "count"], var.xmlrpc_action)
    error_message = "xmlrpc_action must be block or count."
  }
}

variable "xmlrpc_allowed_ips" {
  description = "IPv4 CIDRs allowed to call xmlrpc.php on xmlrpc_allowed_hosts (Jetpack's published ranges, https://jetpack.com/ips-v4.txt)"
  type        = list(string)
  default     = []
}

variable "xmlrpc_allowed_hosts" {
  description = "Apex domains whose xmlrpc.php the allowed IPs may call (www. is matched too). Empty blocks xmlrpc.php everywhere"
  type        = list(string)
  default     = []
}

# Rate limiting ------------------------------------------------------------------------------

variable "rate_limit" {
  description = "Requests per IP in 5 minutes to the login paths before the rate limit rule matches"
  type        = number
  default     = 100
}

variable "rate_limit_action" {
  description = "Action when an IP passes rate_limit on the login paths: block or count"
  type        = string
  default     = "count"

  validation {
    condition     = contains(["block", "count"], var.rate_limit_action)
    error_message = "rate_limit_action must be block or count."
  }
}

variable "rate_limit_paths" {
  description = "URI path prefixes (lower case) the rate limit applies to. At least two"
  type        = list(string)
  default     = ["/wp-login.php", "/login"]

  validation {
    condition     = length(var.rate_limit_paths) >= 2
    error_message = "rate_limit_paths needs at least two prefixes (it is an OR of them)."
  }
}

# Logging ------------------------------------------------------------------------------------

variable "redacted_headers" {
  description = "Request headers (lower case) kept out of the WAF logs"
  type        = list(string)
  default     = ["authorization", "cookie"]
}
