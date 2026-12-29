# -----------------------------------------------------------------------------
# Data Sources
# -----------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_ecs_cluster" "this" {
  cluster_name = var.cluster_name
}

data "aws_iam_policy" "ecr_pull" {
  name = var.ecr_pull_policy_name
}

data "aws_subnet" "app" {
  count      = length(var.private_app_subnets)
  cidr_block = element(var.private_app_subnets, count.index)
}

data "aws_sns_topic" "alerts" {
  name = var.alerts_topic_name
}

# -----------------------------------------------------------------------------

locals {
  full_name  = format("%s-%s", local.vpc_name, var.name)
  mysql_name = format("%s-mysql", var.name)
  account_id = data.aws_caller_identity.current.account_id

  # Only hosts whose user data sets this attribute (ci.hosts) take these tasks
  ci_hosts_only = "attribute:ci-host == true"

  # The host folder holding the shared MySQL's socket and password
  mysql_dir = "/run/abd-ci-mysql"

  # Paths as on the mini: the work folder is the same in both containers, so bind mounts
  # made by jobs resolve in the task's own engine
  work_dir   = "/home/runner/work"
  dind_dir   = "/var/run/dind"
  dind_host  = "unix:///var/run/dind/docker.sock"
  runner_uid = 10001

  no_core_dumps = [{ name = "core", softLimit = 0, hardLimit = 0 }]
}
