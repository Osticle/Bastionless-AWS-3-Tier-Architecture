variable "project_name" {
  description = "Lowercase alphanumeric/hyphen prefix used for AWS resource names and tags."
  type        = string
  default     = "bastionless-3tier"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.project_name)) && length(var.project_name) <= 20
    error_message = "project_name must contain only lowercase letters, numbers, and hyphens, and be at most 20 characters."
  }
}

variable "aws_region" {
  description = "AWS region for baseline lab resources."
  type        = string
  default     = "ap-southeast-1"
}

variable "aws_profile" {
  description = "Optional AWS CLI profile name for Terraform provider authentication."
  type        = string
  default     = ""
}

variable "vpc_cidr" {
  description = "IPv4 CIDR block for the baseline VPC."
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

variable "ec2_ami_id" {
  description = "Amazon Linux 2023 AMI ID in ap-southeast-1."
  type        = string
  default     = "ami-026b70e9abd9fa20f"
}

variable "ec2_instance_type" {
  description = "EC2 instance type for the baseline web server."
  type        = string
  default     = "t3.micro"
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
  description = "Master password for the RDS instance (supply via TF_VAR_db_password or untracked tfvars when create_rds = true)."
  type        = string
  sensitive   = true
  default     = null
}

# Granular deployment toggles to enable or disable individual resource groups per lab run.
variable "create_vpc" {
  description = "Create the baseline VPC."
  type        = bool
  default     = true
}

variable "create_public_subnets" {
  description = "Create the AZ1 and AZ2 public subnets."
  type        = bool
  default     = true
}

variable "create_private_app_subnets" {
  description = "Create the AZ1 and AZ2 private application subnets."
  type        = bool
  default     = true
}

variable "create_private_db_subnets" {
  description = "Create the AZ1 and AZ2 private database subnets."
  type        = bool
  default     = true
}

variable "create_igw" {
  description = "Create the Internet Gateway and public route table default route."
  type        = bool
  default     = true
}

variable "create_nat_gateway" {
  description = "Create the Elastic IP and NAT Gateway (hourly charge when true)."
  type        = bool
  default     = false
}

variable "create_iam_ssm" {
  description = "Create the EC2 SSM IAM role and instance profile."
  type        = bool
  default     = true
}

variable "create_ec2_sg" {
  description = "Create the EC2 security group."
  type        = bool
  default     = true
}

variable "create_rds_sg" {
  description = "Create the RDS security group."
  type        = bool
  default     = true
}

variable "create_ec2" {
  description = "Create the baseline EC2 web server in AZ1."
  type        = bool
  default     = false
}

variable "create_rds" {
  description = "Create the DB subnet group and RDS MySQL instance."
  type        = bool
  default     = false
}

variable "rds_multi_az" {
  description = "Enable Multi-AZ standby for the RDS instance."
  type        = bool
  default     = true
}
