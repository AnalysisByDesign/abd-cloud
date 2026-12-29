# --------------------------------------------------------------------------------------------
# Execution role (ECS starting the tasks). Neither task has a role of its own.
# --------------------------------------------------------------------------------------------

data "aws_iam_policy_document" "ecs_tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "execution" {
  name               = format("%s-ecs-%s-execution", local.vpc_name, var.name)
  description        = format("ECS execution role for %s", local.full_name)
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json

  tags = local.common_tags
}

resource "aws_iam_role_policy_attachment" "execution_ecr_pull" {
  role       = aws_iam_role.execution.name
  policy_arn = data.aws_iam_policy.ecr_pull.arn
}

data "aws_iam_policy_document" "execution" {
  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${module.log_group.groups_arn[0]}:*"]
  }
}

resource "aws_iam_role_policy" "execution" {
  name   = "service"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution.json
}

# --------------------------------------------------------------------------------------------
# The mini's trigger (abd-fleet-trigger). No aws_iam_access_key on purpose: its secret would
# be written to the state. The key is made by hand and put straight on the mini.
# --------------------------------------------------------------------------------------------

resource "aws_iam_user" "trigger" {
  name = format("%s-trigger-mini", var.name)

  tags = merge(local.common_tags, { Purpose = "Starts CI runner tasks from the mini" })
}

data "aws_iam_policy_document" "trigger" {
  statement {
    sid       = "StartRunnerTasks"
    actions   = ["ecs:RunTask"]
    resources = ["${aws_ecs_task_definition.runner.arn_without_revision}:*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [data.aws_ecs_cluster.this.arn]
    }
  }

  statement {
    sid       = "CountTasks"
    actions   = ["ecs:ListTasks", "ecs:DescribeTasks"]
    resources = ["*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [data.aws_ecs_cluster.this.arn]
    }
  }

  statement {
    sid       = "PassExecutionRole"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.execution.arn]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_user_policy" "trigger" {
  name   = "start-ci-runners"
  user   = aws_iam_user.trigger.name
  policy = data.aws_iam_policy_document.trigger.json
}
