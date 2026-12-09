variable "project_name" {
  description = "Lowercase alphanumeric/hyphen prefix used for AWS resource names and tags."
  type        = string
  default     = "bastionless-3tier"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.project_name)) && length(var.project_name) <= 20
    error_message = "project_name must contain only lowercase letters, numbers, and hyphens, and be at most 20 characters."
  }
}

variable "bucket_suffix" {
  description = "Globally unique lowercase alphanumeric/hyphen suffix appended to default S3 bucket names."
  type        = string
  default     = "example-suffix"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]*[a-z0-9]$", var.bucket_suffix)) && length(var.bucket_suffix) <= 30
    error_message = "bucket_suffix must be 2 to 30 characters of lowercase letters, numbers, and hyphens, starting and ending with a letter or number."
  }
}

variable "aws_region" {
  description = "AWS region for production 3-tier resources."
  type        = string
  default     = "ap-southeast-1"
}

variable "aws_profile" {
  description = "Optional AWS CLI profile name for Terraform provider authentication."
  type        = string
  default     = ""
}

variable "vpc_cidr" {
  description = "IPv4 CIDR block for the application VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "az1" {
  description = "Primary Availability Zone."
  type        = string
  default     = "ap-southeast-1a"
}

variable "az2" {
  description = "Secondary Availability Zone."
  type        = string
  default     = "ap-southeast-1b"
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for the AZ1 and AZ2 public subnets."
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "private_app_subnet_cidrs" {
  description = "CIDR blocks for the AZ1 and AZ2 private application subnets."
  type        = list(string)
  default     = ["10.0.11.0/24", "10.0.12.0/24"]
}

variable "private_db_subnet_cidrs" {
  description = "CIDR blocks for the AZ1 and AZ2 private database subnets."
  type        = list(string)
  default     = ["10.0.21.0/24", "10.0.22.0/24"]
}

variable "artifacts_bucket_name" {
  description = "Optional override for the backend release artifacts S3 bucket name (defaults to <project_name>-artifacts-<bucket_suffix>)."
  type        = string
  default     = ""
}

variable "frontend_bucket_name" {
  description = "Optional override for the React SPA static frontend S3 bucket name (defaults to <project_name>-frontend-<bucket_suffix>)."
  type        = string
  default     = ""
}

variable "media_bucket_name" {
  description = "Optional override for the uploaded media S3 bucket name (defaults to <project_name>-media-<bucket_suffix>)."
  type        = string
  default     = ""
}

variable "ec2_ami_id" {
  description = "Amazon Linux 2023 AMI ID in ap-southeast-1 for the backend launch template."
  type        = string
  default     = "ami-09b1f4c7613f17e6c"
}

variable "ec2_instance_type" {
  description = "EC2 instance type for the backend launch template."
  type        = string
  default     = "t3.micro"
}

variable "ec2_root_volume_size" {
  description = "Encrypted gp3 root EBS volume size in GiB for backend instances."
  type        = number
  default     = 16
}

variable "rds_engine_version" {
  description = "MySQL 8.4 LTS engine version."
  type        = string
  default     = "8.4.13"
}

variable "rds_instance_class" {
  description = "RDS DB instance class."
  type        = string
  default     = "db.t3.micro"
}

variable "rds_allocated_storage" {
  description = "Initial RDS gp3 storage size in GiB."
  type        = number
  default     = 20
}

variable "rds_max_allocated_storage" {
  description = "Maximum RDS storage autoscaling limit in GiB."
  type        = number
  default     = 50
}

variable "rds_backup_retention_period" {
  description = "Automated RDS backup retention period in days."
  type        = number
  default     = 7
}

variable "rds_backup_window" {
  description = "Preferred UTC daily backup window for the RDS instance."
  type        = string
  default     = "18:00-18:30"
}

variable "rds_maintenance_window" {
  description = "Preferred UTC weekly maintenance window for the RDS instance."
  type        = string
  default     = "sun:19:00-sun:20:00"
}

variable "rds_monitoring_interval" {
  description = "RDS Enhanced Monitoring interval in seconds (0 disables Enhanced Monitoring)."
  type        = number
  default     = 0
}

variable "rds_monitoring_role_arn" {
  description = "IAM role ARN for RDS Enhanced Monitoring when rds_monitoring_interval > 0."
  type        = string
  default     = ""
}

variable "db_name" {
  description = "Initial MySQL database name."
  type        = string
  default     = "lostitems"
}

variable "db_username" {
  description = "Master username for the RDS instance."
  type        = string
  default     = "admin"
}

variable "db_password" {
  description = "Master password for the RDS instance and SSM Parameter Store."
  type        = string
  sensitive   = true
}

variable "origin_verify_secret" {
  description = "Shared secret header value (X-Origin-Verify) stored in SSM Parameter Store."
  type        = string
  default     = ""
  sensitive   = true

  validation {
    condition     = var.origin_verify_secret == "" || length(var.origin_verify_secret) >= 24
    error_message = "origin_verify_secret must be empty or at least 24 characters long."
  }
}

variable "cors_origins" {
  description = "Comma-separated allowed CORS origins for the backend API."
  type        = string
  default     = "http://localhost:3000"
}

variable "alb_ingress_cidrs" {
  description = "Allowed IPv4 CIDRs for ALB HTTP 80 ingress when restrict_alb_to_cloudfront is false."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# Cost and deployment stage toggles
variable "create_nat_gateway" {
  description = "Create the primary Elastic IP and NAT Gateway (hourly charge when true)."
  type        = bool
  default     = true
}

variable "enable_ha_nat" {
  description = "Create a secondary Elastic IP and NAT Gateway in AZ2 for multi-AZ NAT resilience."
  type        = bool
  default     = false
}

variable "create_rds" {
  description = "Create the DB subnet group, MySQL 8.4 parameter group, and RDS instance."
  type        = bool
  default     = true
}

variable "rds_multi_az" {
  description = "Enable Multi-AZ standby for the RDS instance."
  type        = bool
  default     = true
}

variable "create_alb_asg" {
  description = "Create the Target Group, ALB, Launch Template, and Auto Scaling Group."
  type        = bool
  default     = true
}

variable "restrict_alb_to_cloudfront" {
  description = "Restrict ALB TCP 80 ingress to the AWS CloudFront origin-facing managed prefix list."
  type        = bool
  default     = false
}

variable "create_phase3_prereqs" {
  description = "Create edge prerequisites (frontend/media S3 buckets, IAM media access, SSM origin_verify_secret, CloudFront OAC, and SPA rewrite function)."
  type        = bool
  default     = false
}

variable "create_s3_cloudfront" {
  description = "Create the CloudFront distribution and S3 OAC bucket policies."
  type        = bool
  default     = false
}

variable "create_observability" {
  description = "Create CloudTrail, alarms, dashboard, and IAM RBAC resources."
  type        = bool
  default     = false
}

variable "logs_bucket_name" {
  description = "Optional override for the CloudTrail audit logs S3 bucket name (defaults to <project_name>-logs-<bucket_suffix>)."
  type        = string
  default     = ""
}

variable "logs_expiration_days" {
  description = "Lifecycle expiration period in days for CloudTrail logs."
  type        = number
  default     = 90

  validation {
    condition     = var.logs_expiration_days >= 30 && var.logs_expiration_days <= 90
    error_message = "logs_expiration_days must be between 30 and 90 days."
  }
}

variable "cw_namespace" {
  description = "CloudWatch custom metrics namespace for the backend API."
  type        = string
  default     = "Bastionless3Tier/API"
}

variable "cw_environment" {
  description = "Environment dimension value for custom metrics and SSM parameter paths."
  type        = string
  default     = "prod"
}

variable "alert_email" {
  description = "Optional email address subscribed to the SNS alert topic."
  type        = string
  default     = ""
}

variable "alb_arn_suffix" {
  description = "Optional fallback ALB ARN suffix for the 5XX alarm when create_alb_asg = false."
  type        = string
  default     = ""
}

variable "alb_origin_domain_name" {
  description = "Fallback ALB DNS name so CloudFront stays valid when create_alb_asg = false."
  type        = string
  default     = ""
}

variable "cloudfront_price_class" {
  description = "CloudFront distribution price class."
  type        = string
  default     = "PriceClass_200"
}
