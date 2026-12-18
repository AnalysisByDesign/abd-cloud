# ============================================================================================
#                                      Common
# ============================================================================================

# Required -----------------------------------------------------------------------------------

variable "acct_apex" {
  description = "Account where Apex domain can be found"
  type        = string
}

# ============================================================================================
#                                      Remote access policy
# ============================================================================================

# Required -----------------------------------------------------------------------------------

variable "acct_auth" {
  description = "Authentication account number"
  type        = string
}

# Optional -----------------------------------------------------------------------------------
variable "remote_automation_hub" {
  description = "Is this account the remote automation hub for automation"
  default     = false
}

variable "remote_access_name" {
  description = "The IAM policy describing cross account role assumption"
  type        = string
  default     = "automation"
}

variable "remote_access_description" {
  description = "The IAM policy describing cross account role assumption"
  type        = string
  default     = "Role used by automation"
}

# ============================================================================================
#                                    Password Policy Rules
# ============================================================================================

# Required -----------------------------------------------------------------------------------

# NONE

# Optional -----------------------------------------------------------------------------------

variable "minimum_password_length" {
  default = 10
}

variable "password_reuse_prevention" {
  default = 5
}

variable "require_lowercase_characters" {
  default = true
}

variable "require_uppercase_characters" {
  default = true
}

variable "require_numbers" {
  default = true
}

variable "require_symbols" {
  default = true
}

variable "allow_users_to_change_password" {
  default = true
}

variable "hard_expiry" {
  default = true
}

# ============================================================================================
#                                      Route53
# ============================================================================================

# Required -----------------------------------------------------------------------------------

# None

# Optional -----------------------------------------------------------------------------------

variable "delegate_set_name" {
  description = "A reference name for the delegate set"
  type        = string
  default     = ""
}

variable "delegation_enabled" {
  description = "Do we need this sub-domain delegated from our apex domain"
  default     = false
}

variable "use_existing_zones" {
  description = "Re-use existing public and private zones"
  default     = false
}

variable "mx_records" {
  description = "Records to use as MX records for this zone"
  type        = list(string)
  default     = []
}

variable "r53_tags" {
  description = "Additional tags for the Route53 Entries"
  type        = map(string)

  default = {
    "Component" = "account"
  }
}

# ============================================================================================
#                                      NewRelic Monitoring
# ============================================================================================

# Required -----------------------------------------------------------------------------------

variable "newrelic_required" {
  description = "Do we need to have NewRelic monitor the infrastructure for this account"
  default     = false
}

# Optional -----------------------------------------------------------------------------------

#None

# ============================================================================================
#                                      Docker Repository
# ============================================================================================

# Required -----------------------------------------------------------------------------------

# None

# Optional -----------------------------------------------------------------------------------

variable "docker_repository_required" {
  description = "Defines whether we need to build a Docker repository in this account"
  default     = false
}

variable "docker_repository_name" {
  description = "Name of ECR repository"
  type        = string
  default     = "docker-repo"
}

variable "docker_repository_lifecycle_policy" {
  description = "Lifecycle policies for ECR component"
  type        = string
  default     = ""
}

variable "docker_repository_policy_folder" {
  description = "Folder containing policy templates to apply to the bucket"
  type        = string
  default     = "./files"
}

variable "docker_repository_policy_file" {
  description = "Policy template file to apply to the bucket"
  type        = string
  default     = "docker-repo-14-day-expire.tpl.json"
}

# ============================================================================================
#                                   CloudWatch Groups
# ============================================================================================

variable "cloudwatch_tags" {
  description = "Additional tags for CloudWatch"
  type        = map(string)

  default = {
    "Component" = "cloudwatch"
  }
}

variable "cloudwatch_loggroup_names" {
  description = "Log group names for cloudwatch"
  type        = list(string)
  default     = ["infra", "web", "app"]
}

# ============================================================================================
#                                      GitHub Actions OIDC
# ============================================================================================

variable "github_org" {
  description = "GitHub organisation name — set to enable OIDC role creation (management account only)"
  type        = string
  default     = ""
}

variable "github_actions_role_name" {
  description = "Name of the IAM role assumed by GitHub Actions via OIDC"
  type        = string
  default     = "github-actions-terraform"
}

variable "github_repos" {
  description = "Specific repo slugs within github_org permitted to assume the OIDC role"
  type        = list(string)
  default     = []
}

# ============================================================================================
#                                      Alerting
# ============================================================================================

variable "alerts_topic_name" {
  description = "Name of the account-wide SNS topic for alarm notifications (empty for no topic)"
  type        = string
  default     = ""
}

variable "alerts_allow_eventbridge" {
  description = "Give the alerts topic a policy that lets EventBridge rules in this account publish to it"
  type        = bool
  default     = false
}

variable "alerts_tags" {
  description = "Additional tags for the alerts topic"
  type        = map(string)

  default = {
    "Component" = "alerts"
  }
}

variable "budget_ec2_daily_limit" {
  description = "Daily EC2 compute spend in USD that sends an alert to the alerts topic when exceeded (0 for no budget)"
  type        = number
  default     = 0

  validation {
    condition     = var.budget_ec2_daily_limit >= 0
    error_message = "budget_ec2_daily_limit must be 0 (off) or a positive amount in USD."
  }
}

variable "budget_ec2_daily_alert_amounts" {
  description = "Daily EC2 compute spend amounts in USD that each send an alert, e.g. [10, 20] for a second alert if the first is missed (empty to alert at budget_ec2_daily_limit only)"
  type        = list(number)
  default     = []

  validation {
    condition     = length(var.budget_ec2_daily_alert_amounts) <= 10 && alltrue([for a in var.budget_ec2_daily_alert_amounts : a > 0])
    error_message = "budget_ec2_daily_alert_amounts takes up to 10 positive USD amounts (an AWS Budgets limit per budget)."
  }
}

# ============================================================================================
#                                      Recycle Bin
# ============================================================================================

# Optional -----------------------------------------------------------------------------------

variable "enable_recycle_bin" {
  description = "Create Recycle Bin rules that keep deleted EBS snapshots and AMIs in this region for recycle_bin_retention_days"
  type        = bool
  default     = false
}

variable "recycle_bin_retention_days" {
  description = "Days a deleted EBS snapshot or AMI stays in the Recycle Bin before it is gone for good"
  type        = number
  default     = 7

  validation {
    condition     = var.recycle_bin_retention_days >= 1 && var.recycle_bin_retention_days <= 365
    error_message = "recycle_bin_retention_days must be between 1 and 365 (the Recycle Bin limit)."
  }
}

# ============================================================================================
#                                      End of Variable Declarations
# ============================================================================================

