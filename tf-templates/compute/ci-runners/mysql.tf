# --------------------------------------------------------------------------------------------
# Shared MySQL, one per CI host (files/ci-mysql.sh). A daemon service: ECS starts it on each
# host as the host joins, and does not count it when deciding whether a host is idle. No
# network at all; the runners on the same host reach it through its socket.
# --------------------------------------------------------------------------------------------

resource "aws_ecs_task_definition" "mysql" {
  family                   = format("%s-mysql", local.full_name)
  requires_compatibilities = ["EC2"]
  network_mode             = "none"
  execution_role_arn       = aws_iam_role.execution.arn

  container_definitions = jsonencode([{
    name             = "mysql"
    image            = var.mysql_image
    essential        = true
    cpu              = 128
    memory           = var.mysql_memory
    entryPoint       = ["bash", "-c"]
    command          = [file("${path.module}/files/ci-mysql.sh")]
    ulimits          = local.no_core_dumps
    logConfiguration = local.log_configuration["mysql"]

    environment = [
      { name = "BUFFER_POOL", value = var.mysql_buffer_pool },
      { name = "MYSQL_RANDOM_ROOT_PASSWORD", value = "yes" },
      { name = "SOCKET_DIR", value = local.mysql_dir },
      { name = "STALE_HOURS", value = tostring(var.mysql_stale_hours) },
    ]

    mountPoints = [
      { sourceVolume = "data", containerPath = "/var/lib/mysql", readOnly = false },
      { sourceVolume = "ci-mysql", containerPath = local.mysql_dir, readOnly = false },
    ]

    healthCheck = {
      command     = ["CMD-SHELL", "MYSQL_PWD=$(cat ${local.mysql_dir}/password) mysql -uci --socket=${local.mysql_dir}/mysqld.sock -e 'SELECT 1'"]
      interval    = 10
      timeout     = 10
      retries     = 6
      startPeriod = 120
    }
  }])

  runtime_platform {
    cpu_architecture        = "ARM64"
    operating_system_family = "LINUX"
  }

  volume { name = "data" }

  volume {
    name      = "ci-mysql"
    host_path = local.mysql_dir
  }

  tags = merge(local.common_tags, { Name = format("%s-mysql", local.full_name) })
}

module "mysql" {
  source = "../../../../abd-cloud-modules/compute/ecs/service"

  name            = local.mysql_name
  cluster_id      = data.aws_ecs_cluster.this.arn
  task_definition = aws_ecs_task_definition.mysql.arn
  common_tags     = local.common_tags

  scheduling_strategy = "DAEMON"
  desired_count       = null
  launch_type         = "EC2"

  # One per host, so the old one stops before the new one starts
  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100

  placement_constraints = [{ type = "memberOf", expression = local.ci_hosts_only }]
}
