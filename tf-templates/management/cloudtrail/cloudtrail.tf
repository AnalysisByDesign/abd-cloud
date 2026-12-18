# --------------------------------------------------------------------------------------------
# CloudTrail KMS key
# --------------------------------------------------------------------------------------------

data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "cloudtrail_kms" {
  statement {
    sid       = "EnableRootAccess"
    effect    = "Allow"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }

  statement {
    sid       = "AllowCloudTrailDescribeKey"
    effect    = "Allow"
    actions   = ["kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
  }

  statement {
    sid       = "AllowCloudTrailEncrypt"
    effect    = "Allow"
    actions   = ["kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:aws:cloudtrail:arn"
      values = concat(
        ["arn:aws:cloudtrail:*:${data.aws_caller_identity.current.account_id}:trail/*"],
        [for acct in var.cloudtrail_allowed_accounts : "arn:aws:cloudtrail:*:${acct}:trail/*"]
      )
    }
  }

  dynamic "statement" {
    for_each = var.cloudtrail_allowed_accounts
    content {
      sid       = "AllowCrossAccountKeyAccess${statement.key}"
      effect    = "Allow"
      actions   = ["kms:DescribeKey"]
      resources = ["*"]
      principals {
        type        = "AWS"
        identifiers = ["arn:aws:iam::${statement.value}:root"]
      }
    }
  }
}

resource "aws_kms_key" "cloudtrail" {
  count               = var.cloudtrail_hub ? 1 : 0
  description         = "KMS key for CloudTrail log encryption — ${var.cloudtrail_name}"
  enable_key_rotation = true
  policy              = data.aws_iam_policy_document.cloudtrail_kms.json
  tags                = merge(local.common_tags, { Name = "${var.cloudtrail_name}-kms" })
}

resource "aws_kms_alias" "cloudtrail" {
  count         = var.cloudtrail_hub ? 1 : 0
  name          = "alias/${var.cloudtrail_name}"
  target_key_id = aws_kms_key.cloudtrail[0].key_id
}

# --------------------------------------------------------------------------------------------
# CloudTrail
# --------------------------------------------------------------------------------------------

resource "aws_cloudtrail" "this" {
  name                          = var.cloudtrail_name
  s3_bucket_name                = var.s3_name
  s3_key_prefix                 = ""
  include_global_service_events = true
  enable_logging                = true
  is_multi_region_trail         = true
  enable_log_file_validation    = true
  kms_key_id                    = var.cloudtrail_hub ? aws_kms_key.cloudtrail[0].arn : (var.cloudtrail_kms_key_arn != "" ? var.cloudtrail_kms_key_arn : null)

  # Basic selector: management events, plus data events for every S3 object and Lambda
  # function. Used while s3_data_events_exclude_buckets is empty.
  dynamic "event_selector" {
    for_each = length(var.s3_data_events_exclude_buckets) == 0 ? [1] : []
    content {
      read_write_type           = "All"
      include_management_events = true

      data_resource {
        type   = "AWS::Lambda::Function"
        values = ["arn:aws:lambda"]
      }

      data_resource {
        type   = "AWS::S3::Object"
        values = ["arn:aws:s3:::"]
      }
    }
  }

  # Advanced selectors: the same events, minus S3 object events in the excluded buckets.
  # A trail takes one kind of selector or the other, never both.
  dynamic "advanced_event_selector" {
    for_each = length(var.s3_data_events_exclude_buckets) > 0 ? [1] : []
    content {
      name = "Management events"
      field_selector {
        field  = "eventCategory"
        equals = ["Management"]
      }
    }
  }

  dynamic "advanced_event_selector" {
    for_each = length(var.s3_data_events_exclude_buckets) > 0 ? [1] : []
    content {
      name = "Lambda data events"
      field_selector {
        field  = "eventCategory"
        equals = ["Data"]
      }
      field_selector {
        field  = "resources.type"
        equals = ["AWS::Lambda::Function"]
      }
    }
  }

  dynamic "advanced_event_selector" {
    for_each = length(var.s3_data_events_exclude_buckets) > 0 ? [1] : []
    content {
      name = "S3 data events, excluding some buckets"
      field_selector {
        field  = "eventCategory"
        equals = ["Data"]
      }
      field_selector {
        field  = "resources.type"
        equals = ["AWS::S3::Object"]
      }
      field_selector {
        field           = "resources.ARN"
        not_starts_with = [for b in var.s3_data_events_exclude_buckets : "arn:aws:s3:::${b}/"]
      }
    }
  }

  tags       = merge(local.common_tags, tomap({ "Name" = format("%s", var.cloudtrail_name) }))
  depends_on = [module.cloudtrail-s3]
}
