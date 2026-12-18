# -----------------------------------------------------------------------------
# Regional web ACL on an existing ALB
# -----------------------------------------------------------------------------
# Evaluation order (first terminating match wins):
#   0  allow-trusted-ips       trusted_ips skip everything below
#   1  block-ip-list           blocked_ips
#   2  block-countries         blocked_countries
#   3  allow-jetpack-xmlrpc    xmlrpc.php from Jetpack's ranges on Jetpack sites
#   4  block-xmlrpc            any other xmlrpc.php (password spraying)
#   5  rate-limit-logins       per-IP rate limit on the login paths
#   10+ AWS managed rule groups (count or enforce: managed_rules_mode, or mode per group)

locals {
  waf_tags = merge(local.common_tags, { Name = var.web_acl_name })

  metric_prefix = replace(var.web_acl_name, "-", "")

  xmlrpc_allow = length(var.xmlrpc_allowed_ips) > 0 && length(var.xmlrpc_allowed_hosts) > 0
  # Host header, lower-cased: the apex or www., optionally with the port.
  xmlrpc_host_regex = format("^(www\\.)?(%s)(:443)?$", join("|", [for h in var.xmlrpc_allowed_hosts : replace(lower(h), ".", "\\.")]))
}

data "aws_lb" "this" {
  name = var.alb_name
}

# -----------------------------------------------------------------------------
# IP sets
# -----------------------------------------------------------------------------

resource "aws_wafv2_ip_set" "trusted" {
  count = length(var.trusted_ips) > 0 ? 1 : 0

  name               = "${var.web_acl_name}-trusted"
  description        = "Addresses allowed through the ${var.web_acl_name} web ACL without inspection"
  scope              = "REGIONAL"
  ip_address_version = "IPV4"
  addresses          = var.trusted_ips

  tags = local.waf_tags
}

resource "aws_wafv2_ip_set" "blocked" {
  name               = "${var.web_acl_name}-blocked"
  description        = "Addresses always blocked by the ${var.web_acl_name} web ACL"
  scope              = "REGIONAL"
  ip_address_version = "IPV4"
  addresses          = var.blocked_ips

  tags = local.waf_tags
}

resource "aws_wafv2_ip_set" "xmlrpc_allowed" {
  count = local.xmlrpc_allow ? 1 : 0

  name               = "${var.web_acl_name}-jetpack"
  description        = "Jetpack ranges allowed to call xmlrpc.php"
  scope              = "REGIONAL"
  ip_address_version = "IPV4"
  addresses          = var.xmlrpc_allowed_ips

  tags = local.waf_tags
}

# -----------------------------------------------------------------------------
# Web ACL
# -----------------------------------------------------------------------------

resource "aws_wafv2_web_acl" "this" {
  name        = var.web_acl_name
  description = "Protects the ${var.alb_name} load balancer"
  scope       = "REGIONAL"

  default_action {
    allow {}
  }

  dynamic "rule" {
    for_each = length(var.trusted_ips) > 0 ? [true] : []
    content {
      name     = "allow-trusted-ips"
      priority = 0

      action {
        allow {}
      }

      statement {
        ip_set_reference_statement {
          arn = aws_wafv2_ip_set.trusted[0].arn
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.metric_prefix}AllowTrustedIps"
        sampled_requests_enabled   = true
      }
    }
  }

  rule {
    name     = "block-ip-list"
    priority = 1

    action {
      block {}
    }

    statement {
      ip_set_reference_statement {
        arn = aws_wafv2_ip_set.blocked.arn
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.metric_prefix}BlockIpList"
      sampled_requests_enabled   = true
    }
  }

  dynamic "rule" {
    for_each = length(var.blocked_countries) > 0 ? [true] : []
    content {
      name     = "block-countries"
      priority = 2

      action {
        block {}
      }

      statement {
        geo_match_statement {
          country_codes = var.blocked_countries
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.metric_prefix}BlockCountries"
        sampled_requests_enabled   = true
      }
    }
  }

  # Jetpack's own calls to xmlrpc.php on the sites that use it. Allowing them here also
  # keeps them clear of the WordPress managed rules, which block xmlrpc.php.
  dynamic "rule" {
    for_each = local.xmlrpc_allow ? [true] : []
    content {
      name     = "allow-jetpack-xmlrpc"
      priority = 3

      action {
        allow {}
      }

      statement {
        and_statement {
          statement {
            byte_match_statement {
              search_string         = "/xmlrpc.php"
              positional_constraint = "ENDS_WITH"
              field_to_match {
                uri_path {}
              }
              text_transformation {
                priority = 0
                type     = "LOWERCASE"
              }
            }
          }
          statement {
            ip_set_reference_statement {
              arn = aws_wafv2_ip_set.xmlrpc_allowed[0].arn
            }
          }
          statement {
            regex_match_statement {
              regex_string = local.xmlrpc_host_regex
              field_to_match {
                single_header {
                  name = "host"
                }
              }
              text_transformation {
                priority = 0
                type     = "LOWERCASE"
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.metric_prefix}AllowJetpackXmlrpc"
        sampled_requests_enabled   = true
      }
    }
  }

  rule {
    name     = "block-xmlrpc"
    priority = 4

    action {
      dynamic "block" {
        for_each = var.xmlrpc_action == "block" ? [true] : []
        content {}
      }
      dynamic "count" {
        for_each = var.xmlrpc_action == "count" ? [true] : []
        content {}
      }
    }

    statement {
      byte_match_statement {
        search_string         = "/xmlrpc.php"
        positional_constraint = "ENDS_WITH"
        field_to_match {
          uri_path {}
        }
        text_transformation {
          priority = 0
          type     = "LOWERCASE"
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.metric_prefix}BlockXmlrpc"
      sampled_requests_enabled   = true
    }
  }

  rule {
    name     = "rate-limit-logins"
    priority = 5

    action {
      dynamic "block" {
        for_each = var.rate_limit_action == "block" ? [true] : []
        content {}
      }
      dynamic "count" {
        for_each = var.rate_limit_action == "count" ? [true] : []
        content {}
      }
    }

    statement {
      rate_based_statement {
        limit                 = var.rate_limit
        aggregate_key_type    = "IP"
        evaluation_window_sec = 300

        scope_down_statement {
          or_statement {
            dynamic "statement" {
              for_each = var.rate_limit_paths
              content {
                byte_match_statement {
                  search_string         = statement.value
                  positional_constraint = "STARTS_WITH"
                  field_to_match {
                    uri_path {}
                  }
                  text_transformation {
                    priority = 0
                    type     = "LOWERCASE"
                  }
                }
              }
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.metric_prefix}RateLimitLogins"
      sampled_requests_enabled   = true
    }
  }

  dynamic "rule" {
    for_each = { for g in var.managed_rule_groups : g.name => g }
    content {
      name     = rule.value.name
      priority = rule.value.priority

      override_action {
        dynamic "count" {
          for_each = coalesce(rule.value.mode, var.managed_rules_mode) == "count" ? [true] : []
          content {}
        }
        dynamic "none" {
          for_each = coalesce(rule.value.mode, var.managed_rules_mode) == "enforce" ? [true] : []
          content {}
        }
      }

      statement {
        managed_rule_group_statement {
          name        = rule.value.name
          vendor_name = "AWS"

          dynamic "rule_action_override" {
            for_each = rule.value.count_rules
            content {
              name = rule_action_override.value
              action_to_use {
                count {}
              }
            }
          }
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "${local.metric_prefix}${replace(rule.value.name, "AWSManagedRules", "")}"
        sampled_requests_enabled   = true
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = local.metric_prefix
    sampled_requests_enabled   = true
  }

  tags = local.waf_tags
}

resource "aws_wafv2_web_acl_association" "this" {
  resource_arn = data.aws_lb.this.arn
  web_acl_arn  = aws_wafv2_web_acl.this.arn
}
