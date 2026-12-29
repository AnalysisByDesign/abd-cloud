# --------------------------------------------------------------------------------------------
# Daily spend on the CI hosts' instance types, to the alerts topic. The account's EC2 budget
# is set too high to notice them. It alerts only, hours after the spend; what limits spend is
# the ci.hosts maximum. Counts every instance of these types, so nothing else should use them.
# --------------------------------------------------------------------------------------------

resource "aws_budgets_budget" "ci_hosts" {
  name         = format("%s-ci-hosts-daily", var.account_name)
  budget_type  = "COST"
  time_unit    = "DAILY"
  limit_amount = format("%.2f", var.budget_daily_limit)
  limit_unit   = "USD"

  cost_filter {
    name   = "InstanceType"
    values = var.budget_instance_types
  }

  cost_types {
    include_credit = false
    include_refund = false
  }

  notification {
    comparison_operator       = "GREATER_THAN"
    threshold                 = 100
    threshold_type            = "PERCENTAGE"
    notification_type         = "ACTUAL"
    subscriber_sns_topic_arns = [data.aws_sns_topic.alerts.arn]
  }

  tags = local.common_tags
}
