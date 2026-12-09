locals {
  alb_alarm_arn_suffix = var.create_alb_asg ? aws_lb.app_alb[0].arn_suffix : var.alb_arn_suffix
  rds_alarm_identifier = try(aws_db_instance.rds[0].identifier, "${var.project_name}-rds")
  asg_alarm_name       = try(aws_autoscaling_group.backend[0].name, "${var.project_name}-asg")
}

# ------------------------------------------------------------------------------
# CloudTrail S3 Logs Bucket & Trail
# ------------------------------------------------------------------------------

resource "aws_s3_bucket" "logs" {
  count  = var.create_observability ? 1 : 0
  bucket = local.logs_bucket_name

  tags = {
    Name = "${var.project_name}-logs"
  }
}

resource "aws_s3_bucket_public_access_block" "logs" {
  count  = var.create_observability ? 1 : 0
  bucket = aws_s3_bucket.logs[0].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  count  = var.create_observability ? 1 : 0
  bucket = aws_s3_bucket.logs[0].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  count  = var.create_observability ? 1 : 0
  bucket = aws_s3_bucket.logs[0].id

  rule {
    id     = "expire-cloudtrail-logs"
    status = "Enabled"

    filter {}

    expiration {
      days = var.logs_expiration_days
    }
  }
}

resource "aws_s3_bucket_policy" "logs" {
  count  = var.create_observability ? 1 : 0
  bucket = aws_s3_bucket.logs[0].id

  depends_on = [aws_s3_bucket_public_access_block.logs]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AWSCloudTrailAclCheck"
        Effect = "Allow"
        Principal = {
          Service = "cloudtrail.amazonaws.com"
        }
        Action   = "s3:GetBucketAcl"
        Resource = aws_s3_bucket.logs[0].arn
        Condition = {
          StringEquals = {
            "AWS:SourceArn" = "arn:aws:cloudtrail:${var.aws_region}:${data.aws_caller_identity.current.account_id}:trail/${var.project_name}-trail"
          }
        }
      },
      {
        Sid    = "AWSCloudTrailWrite"
        Effect = "Allow"
        Principal = {
          Service = "cloudtrail.amazonaws.com"
        }
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.logs[0].arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*"
        Condition = {
          StringEquals = {
            "s3:x-amz-acl"  = "bucket-owner-full-control"
            "AWS:SourceArn" = "arn:aws:cloudtrail:${var.aws_region}:${data.aws_caller_identity.current.account_id}:trail/${var.project_name}-trail"
          }
        }
      }
    ]
  })
}

resource "aws_cloudtrail" "main" {
  count = var.create_observability ? 1 : 0

  name                          = "${var.project_name}-trail"
  s3_bucket_name                = aws_s3_bucket.logs[0].id
  include_global_service_events = true
  is_multi_region_trail         = true
  enable_log_file_validation    = true

  advanced_event_selector {
    name = "Management events"

    field_selector {
      field  = "eventCategory"
      equals = ["Management"]
    }
  }

  dynamic "advanced_event_selector" {
    for_each = (var.create_phase3_prereqs || var.create_s3_cloudfront) ? [1] : []

    content {
      name = "S3 media files data events"

      field_selector {
        field  = "eventCategory"
        equals = ["Data"]
      }

      field_selector {
        field  = "resources.type"
        equals = ["AWS::S3::Object"]
      }

      field_selector {
        field       = "resources.ARN"
        starts_with = ["${aws_s3_bucket.media[0].arn}/files/"]
      }
    }
  }

  depends_on = [aws_s3_bucket_policy.logs]

  tags = {
    Name = "${var.project_name}-trail"
  }
}

# ------------------------------------------------------------------------------
# SNS Alert Topic & 4 CloudWatch Alarms
# ------------------------------------------------------------------------------

resource "aws_sns_topic" "alert_topic" {
  count = var.create_observability ? 1 : 0
  name  = "${var.project_name}-alert-topic"

  tags = {
    Name = "${var.project_name}-alert-topic"
  }
}

resource "aws_sns_topic_subscription" "alert_email" {
  count     = var.create_observability && var.alert_email != "" ? 1 : 0
  topic_arn = aws_sns_topic.alert_topic[0].arn
  protocol  = "email"
  endpoint  = var.alert_email
}

resource "aws_cloudwatch_metric_alarm" "rds_low_storage" {
  count = var.create_observability ? 1 : 0

  alarm_name          = "${var.project_name}-rds-low-storage"
  alarm_description   = "Alert when RDS FreeStorageSpace drops below 4 GiB (4294967296 bytes)."
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 1
  metric_name         = "FreeStorageSpace"
  namespace           = "AWS/RDS"
  period              = 300
  statistic           = "Average"
  threshold           = 4294967296
  treat_missing_data  = "notBreaching"

  dimensions = {
    DBInstanceIdentifier = local.rds_alarm_identifier
  }

  alarm_actions = [aws_sns_topic.alert_topic[0].arn]

  tags = {
    Name = "${var.project_name}-rds-low-storage"
  }
}

resource "aws_cloudwatch_metric_alarm" "ec2_low_cpu_credit" {
  count = var.create_observability ? 1 : 0

  alarm_name          = "${var.project_name}-ec2-low-cpu-credit"
  alarm_description   = "Alert when ASG minimum CPUCreditBalance drops below 20."
  comparison_operator = "LessThanThreshold"
  evaluation_periods  = 1
  metric_name         = "CPUCreditBalance"
  namespace           = "AWS/EC2"
  period              = 300
  statistic           = "Minimum"
  threshold           = 20
  treat_missing_data  = "notBreaching"

  dimensions = {
    AutoScalingGroupName = local.asg_alarm_name
  }

  alarm_actions = [aws_sns_topic.alert_topic[0].arn]

  tags = {
    Name = "${var.project_name}-ec2-low-cpu-credit"
  }
}

resource "aws_cloudwatch_metric_alarm" "asg_high_cpu" {
  count = var.create_observability ? 1 : 0

  alarm_name          = "${var.project_name}-asg-high-cpu"
  alarm_description   = "Alert when ASG average CPUUtilization exceeds 70%."
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  period              = 300
  statistic           = "Average"
  threshold           = 70
  treat_missing_data  = "notBreaching"

  dimensions = {
    AutoScalingGroupName = local.asg_alarm_name
  }

  alarm_actions = [aws_sns_topic.alert_topic[0].arn]

  tags = {
    Name = "${var.project_name}-asg-high-cpu"
  }
}

resource "aws_cloudwatch_metric_alarm" "alb_5xx" {
  count = var.create_observability && (var.create_alb_asg || var.alb_arn_suffix != "") ? 1 : 0

  alarm_name          = "${var.project_name}-alb-5xx"
  alarm_description   = "Alert when ALB target 5XX errors exceed 5 in 5 minutes."
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "HTTPCode_Target_5XX_Count"
  namespace           = "AWS/ApplicationELB"
  period              = 300
  statistic           = "Sum"
  threshold           = 5
  treat_missing_data  = "notBreaching"

  dimensions = {
    LoadBalancer = local.alb_alarm_arn_suffix
  }

  alarm_actions = [aws_sns_topic.alert_topic[0].arn]

  tags = {
    Name = "${var.project_name}-alb-5xx"
  }
}

# ------------------------------------------------------------------------------
# CloudWatch Dashboard
# ------------------------------------------------------------------------------

resource "aws_cloudwatch_dashboard" "main" {
  count          = var.create_observability ? 1 : 0
  dashboard_name = "${var.project_name}-dashboard"

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "metric"
        x      = 0
        y      = 0
        width  = 12
        height = 6
        properties = {
          title   = "${var.cw_namespace} API Requests & Errors"
          region  = var.aws_region
          stat    = "Sum"
          period  = 300
          view    = "timeSeries"
          stacked = false
          metrics = [
            [var.cw_namespace, "RequestCount", "Environment", var.cw_environment],
            [".", "Error4xxCount", ".", "."],
            [".", "Error5xxCount", ".", "."],
            [".", "ItemWriteCount", ".", "."],
            [".", "DbErrorCount", ".", "."]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 0
        width  = 12
        height = 6
        properties = {
          title   = "${var.cw_namespace} API Latency (ms)"
          region  = var.aws_region
          stat    = "Average"
          period  = 300
          view    = "timeSeries"
          stacked = false
          metrics = [
            [var.cw_namespace, "ApiLatencyMs", "Environment", var.cw_environment]
          ]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 6
        width  = 12
        height = 6
        properties = {
          title   = "${var.project_name}-asg CPU Utilization & Credit Balance"
          region  = var.aws_region
          period  = 300
          view    = "timeSeries"
          stacked = false
          metrics = [
            ["AWS/EC2", "CPUUtilization", "AutoScalingGroupName", local.asg_alarm_name, { stat = "Average" }],
            [".", "CPUCreditBalance", ".", ".", { stat = "Minimum", yAxis = "right" }]
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 6
        width  = 12
        height = 6
        properties = {
          title   = "${var.project_name}-rds CPU & Free Storage"
          region  = var.aws_region
          period  = 300
          view    = "timeSeries"
          stacked = false
          metrics = [
            ["AWS/RDS", "CPUUtilization", "DBInstanceIdentifier", local.rds_alarm_identifier, { stat = "Average" }],
            [".", "FreeStorageSpace", ".", ".", { stat = "Average", yAxis = "right" }]
          ]
        }
      }
    ]
  })
}

# ------------------------------------------------------------------------------
# IAM RBAC Groups, Policies & Operators
# ------------------------------------------------------------------------------

resource "aws_iam_policy" "builder_scoped" {
  count       = var.create_observability ? 1 : 0
  name        = "${var.project_name}-builder-scoped-policy"
  description = "Allow ${var.project_name}-* IAM/PassRole management for builders while explicitly denying Billing/Cost/Account actions"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ManageProjectIamRolesAndPolicies"
        Effect = "Allow"
        Action = [
          "iam:Get*",
          "iam:List*",
          "iam:CreateRole",
          "iam:CreatePolicy",
          "iam:CreatePolicyVersion",
          "iam:CreateInstanceProfile",
          "iam:AttachRolePolicy",
          "iam:AddRoleToInstanceProfile",
          "iam:TagRole",
          "iam:TagPolicy"
        ]
        Resource = [
          "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${var.project_name}-*",
          "arn:aws:iam::${data.aws_caller_identity.current.account_id}:policy/${var.project_name}-*",
          "arn:aws:iam::${data.aws_caller_identity.current.account_id}:instance-profile/${var.project_name}-*"
        ]
      },
      {
        Sid      = "PassProjectEc2Role"
        Effect   = "Allow"
        Action   = ["iam:PassRole"]
        Resource = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/${var.project_name}-*"
        Condition = {
          StringEquals = {
            "iam:PassedToService" = "ec2.amazonaws.com"
          }
        }
      },
      {
        Sid    = "AllowAwsServiceLinkedRoles"
        Effect = "Allow"
        Action = ["iam:CreateServiceLinkedRole"]
        Resource = [
          "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/aws-service-role/rds.amazonaws.com/*",
          "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/aws-service-role/autoscaling.amazonaws.com/*"
        ]
      },
      {
        Sid    = "DenyBillingAndAccount"
        Effect = "Deny"
        Action = [
          "aws-portal:*",
          "billing:*",
          "ce:*",
          "cur:*",
          "account:*",
          "budgets:*"
        ]
        Resource = "*"
      }
    ]
  })

  tags = {
    Name = "${var.project_name}-builder-scoped-policy"
  }
}

resource "aws_iam_policy" "deny_billing" {
  count       = var.create_observability ? 1 : 0
  name        = "${var.project_name}-deny-billing-policy"
  description = "Explicitly deny Billing, Cost Explorer, Budgets, and Account management actions"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "DenyBillingAndAccount"
        Effect = "Deny"
        Action = [
          "aws-portal:*",
          "billing:*",
          "ce:*",
          "cur:*",
          "account:*",
          "budgets:*"
        ]
        Resource = "*"
      }
    ]
  })

  tags = {
    Name = "${var.project_name}-deny-billing-policy"
  }
}

resource "aws_iam_group" "builders" {
  count = var.create_observability ? 1 : 0
  name  = "${var.project_name}-builders"
}

locals {
  builder_managed_policies = var.create_observability ? {
    ec2        = "arn:aws:iam::aws:policy/AmazonEC2FullAccess"
    rds        = "arn:aws:iam::aws:policy/AmazonRDSFullAccess"
    s3         = "arn:aws:iam::aws:policy/AmazonS3FullAccess"
    cloudfront = "arn:aws:iam::aws:policy/CloudFrontFullAccess"
    ssm        = "arn:aws:iam::aws:policy/AmazonSSMFullAccess"
    cloudwatch = "arn:aws:iam::aws:policy/CloudWatchFullAccess"
    sns        = "arn:aws:iam::aws:policy/AmazonSNSFullAccess"
    cloudtrail = "arn:aws:iam::aws:policy/AWSCloudTrail_FullAccess"
    scoped     = aws_iam_policy.builder_scoped[0].arn
  } : {}
}

resource "aws_iam_group_policy_attachment" "builders" {
  for_each = local.builder_managed_policies

  group      = aws_iam_group.builders[0].name
  policy_arn = each.value
}

resource "aws_iam_group" "auditors" {
  count = var.create_observability ? 1 : 0
  name  = "${var.project_name}-auditors"
}

resource "aws_iam_group_policy_attachment" "auditors_readonly" {
  count      = var.create_observability ? 1 : 0
  group      = aws_iam_group.auditors[0].name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

resource "aws_iam_group_policy_attachment" "auditors_deny_billing" {
  count      = var.create_observability ? 1 : 0
  group      = aws_iam_group.auditors[0].name
  policy_arn = aws_iam_policy.deny_billing[0].arn
}

resource "aws_iam_user" "operator" {
  count = var.create_observability ? 1 : 0
  name  = "${var.project_name}-operator"

  tags = {
    Name = "${var.project_name}-operator"
  }
}

resource "aws_iam_user_group_membership" "operator" {
  count  = var.create_observability ? 1 : 0
  user   = aws_iam_user.operator[0].name
  groups = [aws_iam_group.builders[0].name]
}

resource "aws_iam_user" "auditor" {
  count = var.create_observability ? 1 : 0
  name  = "${var.project_name}-auditor"

  tags = {
    Name = "${var.project_name}-auditor"
  }
}

resource "aws_iam_user_group_membership" "auditor" {
  count  = var.create_observability ? 1 : 0
  user   = aws_iam_user.auditor[0].name
  groups = [aws_iam_group.auditors[0].name]
}
