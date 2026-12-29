# --------------------------------------------------------------------------------------------
# Outputs: what abd-fleet-trigger needs for RunTask
# --------------------------------------------------------------------------------------------

output "task_definition_family" {
  description = "Runner task family; RunTask uses its latest revision"
  value       = aws_ecs_task_definition.runner.family
}

output "subnet_ids" {
  description = "Subnets for the runner tasks"
  value       = data.aws_subnet.app[*].id
}

output "security_group_id" {
  description = "Security group for the runner tasks"
  value       = aws_security_group.runner.id
}

output "trigger_user_name" {
  description = "IAM user for the mini's trigger; its access key is made by hand"
  value       = aws_iam_user.trigger.name
}
