# --------------------------------------------------------------------------------------------
# Pull access from outside AWS: one role and one IAM user per entry in var.pull_users
# The role can read the listed repositories and nothing else; the user can only assume it.
# No aws_iam_access_key here on purpose: its secret would be written to the Terraform state.
# The key is created by hand and handed straight to the machine that uses it.
# --------------------------------------------------------------------------------------------

resource "aws_iam_user" "pull" {
  for_each = var.pull_users

  name = each.value.user_name

  tags = merge(local.common_tags, {
    Purpose = "Assumes ${each.value.role_name} only"
  })
}

data "aws_iam_policy_document" "pull_user" {
  for_each = var.pull_users

  statement {
    sid       = "AssumePullRoleOnly"
    actions   = ["sts:AssumeRole"]
    resources = [aws_iam_role.pull[each.key].arn]
  }
}

resource "aws_iam_user_policy" "pull" {
  for_each = var.pull_users

  name   = "${each.value.user_name}-assume-${each.value.role_name}"
  user   = aws_iam_user.pull[each.key].name
  policy = data.aws_iam_policy_document.pull_user[each.key].json
}

data "aws_iam_policy_document" "pull_trust" {
  for_each = var.pull_users

  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "AWS"
      identifiers = [aws_iam_user.pull[each.key].arn]
    }
  }
}

resource "aws_iam_role" "pull" {
  for_each = var.pull_users

  name               = each.value.role_name
  description        = "Pull ${join(", ", each.value.repositories)} from ECR - read only"
  assume_role_policy = data.aws_iam_policy_document.pull_trust[each.key].json

  tags = merge(local.common_tags, {
    Purpose = "Pull ${join(" ", each.value.repositories)} from ECR"
  })
}

data "aws_iam_policy_document" "pull_role" {
  for_each = var.pull_users

  statement {
    sid       = "RegistryLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "PullImages"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:DescribeImages",
      "ecr:GetDownloadUrlForLayer",
    ]
    resources = [for name in each.value.repositories : module.repository[name].repository_arn]
  }
}

resource "aws_iam_role_policy" "pull" {
  for_each = var.pull_users

  name   = "${each.value.role_name}-inline"
  role   = aws_iam_role.pull[each.key].id
  policy = data.aws_iam_policy_document.pull_role[each.key].json
}
