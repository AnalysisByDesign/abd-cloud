# --------------------------------------------------------------------------------------------
# EC2 Recycle Bin: deleted EBS snapshots and AMIs are kept for a while and can be restored
# --------------------------------------------------------------------------------------------
# Region-level rules with no resource tags, so they cover every snapshot and AMI deleted in
# this account and region. Both rules use the same retention: an AMI restored from the bin
# is usable only if its snapshots are restored too.

resource "aws_rbin_rule" "ebs_snapshot" {
  count = var.enable_recycle_bin ? 1 : 0

  description   = "Keep deleted EBS snapshots for ${var.recycle_bin_retention_days} days"
  resource_type = "EBS_SNAPSHOT"

  retention_period {
    retention_period_value = var.recycle_bin_retention_days
    retention_period_unit  = "DAYS"
  }

  tags = merge(local.common_tags, { Name = "${var.account_name}-rbin-ebs-snapshot" })
}

resource "aws_rbin_rule" "ec2_image" {
  count = var.enable_recycle_bin ? 1 : 0

  description   = "Keep deregistered AMIs for ${var.recycle_bin_retention_days} days"
  resource_type = "EC2_IMAGE"

  retention_period {
    retention_period_value = var.recycle_bin_retention_days
    retention_period_unit  = "DAYS"
  }

  tags = merge(local.common_tags, { Name = "${var.account_name}-rbin-ec2-image" })
}
