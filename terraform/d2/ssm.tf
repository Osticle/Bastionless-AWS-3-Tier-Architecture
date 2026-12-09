resource "aws_ssm_parameter" "db_password" {
  name        = "/${var.project_name}/${var.cw_environment}/db_password"
  description = "RDS master password for backend instances"
  type        = "SecureString"
  tier        = "Standard"
  data_type   = "text"
  value       = var.db_password

  tags = {
    Name = "${var.project_name}-db-password"
  }
}

resource "aws_ssm_parameter" "origin_verify_secret" {
  count = var.create_phase3_prereqs || var.create_s3_cloudfront || var.restrict_alb_to_cloudfront ? 1 : 0

  name        = "/${var.project_name}/${var.cw_environment}/origin_verify_secret"
  description = "Shared X-Origin-Verify secret between CloudFront and the ALB"
  type        = "SecureString"
  tier        = "Standard"
  data_type   = "text"
  value       = var.origin_verify_secret

  tags = {
    Name = "${var.project_name}-origin-verify-secret"
  }

  lifecycle {
    precondition {
      condition     = length(var.origin_verify_secret) >= 24
      error_message = "origin_verify_secret must be at least 24 characters long when create_phase3_prereqs, create_s3_cloudfront, or restrict_alb_to_cloudfront is true."
    }
  }
}
