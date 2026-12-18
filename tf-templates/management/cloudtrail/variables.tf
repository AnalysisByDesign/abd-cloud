# --------------------------------------------------------------------------------------------
# REQUIRED PARAMETERS
# You must provide a value for each of these parameters.
# --------------------------------------------------------------------------------------------

# ============================================================================================
#                                      CloudTrail
# ============================================================================================

# Required -----------------------------------------------------------------------------------

variable "cloudtrail_name" {
  description = "The name of the CloudTrail configuration"
  type        = string
}

# Optional -----------------------------------------------------------------------------------

variable "cloudtrail_hub" {
  description = "Is this the CloudTrail central hub"
  default     = false
}

variable "s3_data_events_exclude_buckets" {
  description = "Bucket names whose object-level (data) events the trail leaves out. Empty (the default) keeps the basic selector: management events plus data events for every S3 object and Lambda function. Non-empty switches to advanced selectors that record the same, minus these buckets"
  type        = list(string)
  default     = []
}

# ============================================================================================
#                                      S3 Bucket
# ============================================================================================

# Required -----------------------------------------------------------------------------------

variable "s3_name" {
  description = "The name of the S3 bucket to hold the cloud-trail logs"
  type        = string
}

# Optional -----------------------------------------------------------------------------------

variable "s3_lifecycle_rule" {
  description = "A list of lifecycle rule objects to apply to the bucket"
  type        = list(any)
  default     = []
}

variable "s3_tags" {
  description = "Additional tags for the S3 bucket"
  type        = map(string)
  default     = {}
}

variable "s3_sse_algorithm" {
  description = "Default encryption of the log bucket: aws:kms (its own key, the default) or AES256 (SSE-S3). Log files are encrypted with the trail's KMS key either way"
  type        = string
  default     = "aws:kms"

  validation {
    condition     = contains(["aws:kms", "AES256"], var.s3_sse_algorithm)
    error_message = "s3_sse_algorithm must be aws:kms or AES256."
  }
}

variable "cloudtrail_allowed_accounts" {
  description = "Additional AWS account IDs permitted to use the CloudTrail KMS key (for cross-account log writing)"
  type        = list(string)
  default     = []
}

variable "cloudtrail_kms_key_arn" {
  description = "ARN of an existing KMS key for CloudTrail encryption — used when cloudtrail_hub = false to write to a central account's KMS-encrypted bucket"
  type        = string
  default     = ""
}
