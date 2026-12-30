# --------------------------------------------------------------------------------------------
# Runner task: the runner and its own Docker engine, as a slot on the mini. Started with
# RunTask by abd-fleet-trigger, never as a service: each task runs one job and exits. The
# trigger passes the registration as an override of ACTIONS_RUNNER_JITCONFIG. No task role:
# a job gets no AWS credentials from its task.
#
# awsvpc mode, so both containers share one network and the ports jobs publish answer on
# 127.0.0.1. It also limits an m9g.large or m7g.large to two of these tasks (3 network interfaces).
# --------------------------------------------------------------------------------------------

module "log_group" {
  source = "../../../../abd-cloud-modules/monitoring/cloudwatch/group"

  cloudwatch_loggroup_names = [format("/ecs/%s/%s", local.vpc_name, var.name)]
  retention_in_days         = var.log_retention_days
  common_tags               = local.common_tags
  cloudwatch_tags           = {}
}

locals {
  log_configuration = {
    for c in ["runner", "docker", "mysql"] : c => {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = module.log_group.names_of_groups[0]
        "awslogs-region"        = var.target_region
        "awslogs-stream-prefix" = c
      }
    }
  }

  runner_environment = {
    DOCKER_HOST        = local.dind_host
    IDLE_EXIT_SECONDS  = tostring(var.idle_exit_seconds)
    MYSQL_DIR          = local.mysql_dir
    MYSQL_WAIT_SECONDS = tostring(var.mysql_wait_seconds)
    RUNNER_DIAG_DIR    = "/opt/actions-runner/_diag"
  }

  runner_containers = [
    {
      name              = "docker"
      image             = var.dind_image
      essential         = true
      privileged        = true
      cpu               = 128
      memory            = var.dind_memory
      memoryReservation = var.dind_memory_reservation
      ulimits           = local.no_core_dumps
      logConfiguration  = local.log_configuration["docker"]

      # The socket only, no TCP listener. A new volume is root's, so the work folder is
      # handed to the runner's user first.
      entryPoint = ["sh", "-c"]
      command = [format(
        "chown %d:%d %s && export DOCKER_TLS_CERTDIR= && exec dockerd-entrypoint.sh --host=%s --group=%d",
        local.runner_uid, local.runner_uid, local.work_dir, local.dind_host, local.runner_uid
      )]

      mountPoints = [
        { sourceVolume = "docker-data", containerPath = "/var/lib/docker", readOnly = false },
        { sourceVolume = "docker-sock", containerPath = local.dind_dir, readOnly = false },
        { sourceVolume = "work", containerPath = local.work_dir, readOnly = false },
      ]

      healthCheck = {
        command     = ["CMD-SHELL", "docker -H ${local.dind_host} info >/dev/null 2>&1"]
        interval    = 5
        timeout     = 5
        retries     = 10
        startPeriod = 30
      }
    },
    {
      name             = "runner"
      image            = var.runner_image
      essential        = true
      cpu              = 768
      memory           = var.runner_memory
      command          = ["bash", "-c", file("${path.module}/files/runner.sh")]
      ulimits          = local.no_core_dumps
      logConfiguration = local.log_configuration["runner"]

      environment = [for k in sort(keys(local.runner_environment)) : { name = k, value = local.runner_environment[k] }]
      dependsOn   = [{ containerName = "docker", condition = "HEALTHY" }]

      mountPoints = [
        { sourceVolume = "docker-sock", containerPath = local.dind_dir, readOnly = false },
        { sourceVolume = "work", containerPath = local.work_dir, readOnly = false },
        { sourceVolume = "ci-mysql", containerPath = local.mysql_dir, readOnly = true },
      ]
    },
  ]
}

resource "aws_ecs_task_definition" "runner" {
  family                   = local.full_name
  container_definitions    = jsonencode(local.runner_containers)
  requires_compatibilities = ["EC2"]
  network_mode             = "awsvpc"
  execution_role_arn       = aws_iam_role.execution.arn

  runtime_platform {
    cpu_architecture        = "ARM64"
    operating_system_family = "LINUX"
  }

  # Holds even if a task is started without the ci-hosts capacity provider
  placement_constraints {
    type       = "memberOf"
    expression = local.ci_hosts_only
  }

  # No host path: new for each task, and removed with it
  volume { name = "docker-data" }
  volume { name = "docker-sock" }
  volume { name = "work" }

  volume {
    name      = "ci-mysql"
    host_path = local.mysql_dir
  }

  tags = merge(local.common_tags, { Name = local.full_name })
}

# Outbound only: GitHub, ECR and package registries. Nothing connects in.
resource "aws_security_group" "runner" {
  name        = local.full_name
  description = format("Terraform - CI runner tasks %s", local.full_name)
  vpc_id      = local.vpc_id

  tags = merge(local.common_tags, { Name = local.full_name })
}

resource "aws_vpc_security_group_egress_rule" "runner" {
  security_group_id = aws_security_group.runner.id
  description       = "Terraform - Outbound"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}
