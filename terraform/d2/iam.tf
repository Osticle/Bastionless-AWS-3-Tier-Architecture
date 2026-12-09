data "aws_caller_identity" "current" {}

resource "aws_iam_role" "ec2_app_role" {
  name = "${var.project_name}-ec2-app-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })

  tags = {
    Name = "${var.project_name}-ec2-app-role"
  }
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ec2_app_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_policy" "ec2_app_policy" {
  name        = "${var.project_name}-ec2-app-policy"
  description = "Least-privilege policy for EC2 backend artifact pull and SSM parameter read"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat(
      [
        {
          Sid    = "ReadBackendArtifacts"
          Effect = "Allow"
          Action = ["s3:GetObject"]
          Resource = [
            "arn:aws:s3:::${local.artifacts_bucket_name}/releases/*"
          ]
        },
        {
          Sid    = "ReadAppSsmParameters"
          Effect = "Allow"
          Action = ["ssm:GetParameter"]
          Resource = [
            "arn:aws:ssm:${var.aws_region}:${data.aws_caller_identity.current.account_id}:parameter/${var.project_name}/${var.cw_environment}/*"
          ]
        }
      ],
      var.create_phase3_prereqs || var.create_s3_cloudfront ? [
        {
          Sid    = "ManageMediaUploads"
          Effect = "Allow"
          Action = [
            "s3:PutObject",
            "s3:GetObject",
            "s3:DeleteObject"
          ]
          Resource = [
            "arn:aws:s3:::${local.media_bucket_name}/files/*"
          ]
        }
      ] : [],
      var.create_observability ? [
        {
          Sid      = "PublishBackendCustomMetrics"
          Effect   = "Allow"
          Action   = ["cloudwatch:PutMetricData"]
          Resource = "*"
          Condition = {
            StringEquals = {
              "cloudwatch:namespace" = var.cw_namespace
            }
          }
        }
      ] : []
    )
  })

  tags = {
    Name = "${var.project_name}-ec2-app-policy"
  }

  lifecycle {
    ignore_changes = [description]
  }
}

resource "aws_iam_role_policy_attachment" "ec2_app_policy" {
  role       = aws_iam_role.ec2_app_role.name
  policy_arn = aws_iam_policy.ec2_app_policy.arn
}

resource "aws_iam_instance_profile" "ec2_app_profile" {
  name = "${var.project_name}-ec2-app-profile"
  role = aws_iam_role.ec2_app_role.name

  tags = {
    Name = "${var.project_name}-ec2-app-profile"
  }
}
