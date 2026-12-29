# ============================================================================================
# CI runners
# ============================================================================================

# Required -----------------------------------------------------------------------------------

variable "name" {
  description = "Name of the runner tasks and their resources, without the VPC prefix (e.g. ci-runner)"
  type        = string
}

variable "cluster_name" {
  description = "ECS cluster the CI hosts belong to"
  type        = string
}

variable "runner_image" {
  description = "Full image reference of the runner"
  type        = string
}

variable "dind_image" {
  description = "Full image reference of the Docker engine beside each runner"
  type        = string
}

variable "mysql_image" {
  description = "Full image reference of the shared MySQL"
  type        = string
}

variable "private_app_subnets" {
  description = "CIDR blocks of the subnets the runner tasks use"
  type        = list(string)
}

variable "alerts_topic_name" {
  description = "SNS topic for the budget alert (set account-wide by the account template params)"
  type        = string
}

variable "budget_daily_limit" {
  description = "Alert when one day of the CI hosts' instance types costs more than this many USD"
  type        = number
}

variable "budget_instance_types" {
  description = "Instance types the budget counts; the types ci.hosts runs"
  type        = list(string)
}

# Optional -----------------------------------------------------------------------------------

variable "ecr_pull_policy_name" {
  description = "Managed policy that allows image pulls"
  type        = string
  default     = "ecr-pull-abd"
}

variable "idle_exit_seconds" {
  description = "Seconds a runner waits for a job before its task exits (the mini may have taken it)"
  type        = number
  default     = 300
}

variable "runner_memory" {
  description = "Runner container memory in MiB, reserved and enforced (the mini's slot cap)"
  type        = number
  default     = 2560
}

variable "dind_memory" {
  description = "Docker engine memory limit in MiB. Above what is reserved, so a job can still start its own containers"
  type        = number
  default     = 1280
}

variable "dind_memory_reservation" {
  description = "Docker engine memory reserved in MiB; about 20 MiB is used when a job starts no containers"
  type        = number
  default     = 256
}

variable "mysql_memory" {
  description = "Shared MySQL memory in MiB, reserved and enforced"
  type        = number
  default     = 1024
}

variable "mysql_buffer_pool" {
  description = "Shared MySQL InnoDB buffer pool"
  type        = string
  default     = "512M"
}

variable "mysql_stale_hours" {
  description = "Age at which a job's schema counts as left behind"
  type        = number
  default     = 6
}

variable "log_retention_days" {
  description = "Days to keep the logs"
  type        = number
  default     = 30
}

variable "mysql_wait_seconds" {
  description = "Seconds a runner waits for its host's MySQL before taking a job without it. A new host needs time to pull the image"
  type        = number
  default     = 180
}
