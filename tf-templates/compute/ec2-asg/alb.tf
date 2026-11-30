# --------------------------------------------------------------------------------------------
# Elastic Load Balancer
# --------------------------------------------------------------------------------------------

module "load_balancer" {
  source = "../../../../abd-cloud-modules/compute/alb"

  count = var.enable_load_balancer ? 1 : 0

  # Required variables
  name       = format("%s-%s", local.vpc_name, var.name)
  vpc_id     = local.vpc_id
  subnet_ids = data.aws_subnet.lb[*].id

  security_group_ids = [module.alb-sg[0].id]
  acm_arn            = join("", module.ssl_cert.cert_validation_arn)

  # Health check
  path         = var.alb_health_check_path
  success_code = var.alb_health_check_status

  # Logging and hardening
  access_logs_bucket         = var.alb_access_logs_bucket
  access_logs_prefix         = var.alb_access_logs_prefix
  drop_invalid_header_fields = var.alb_drop_invalid_header_fields
  default_not_found          = var.alb_default_not_found

  common_tags = local.common_tags
}

# --------------------------------------------------------------------------------------------
# Host-header rules for the hosts this ASG serves. Needed once alb_default_not_found is on,
# because only matching requests then reach the target group.
# --------------------------------------------------------------------------------------------

resource "aws_lb_listener_rule" "asg_hosts" {
  for_each = var.enable_load_balancer ? { for r in var.alb_host_rules : tostring(r.priority) => r } : {}

  listener_arn = module.load_balancer[0].aws_lb_listener_arn
  priority     = each.value.priority

  action {
    type             = "forward"
    target_group_arn = module.load_balancer[0].target_group_arn
  }

  condition {
    host_header {
      values = each.value.hosts
    }
  }

  tags = merge(local.common_tags, { Name = format("%s-%s-%s", local.vpc_name, var.name, each.key) })

  lifecycle {
    precondition {
      condition     = !var.alb_default_not_found || length(var.alb_host_rules) > 0
      error_message = "alb_default_not_found needs alb_host_rules, or nothing reaches this ASG."
    }
  }
}
