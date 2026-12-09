# Production Lab Provisioning & FinOps Teardown (`terraform/d2/`)

This folder automates the Multi-AZ 3-tier AWS stack (`>= 1.5.0`, AWS provider `~> 5.0`) for cost-controlled lab provisioning and `$0/hour` teardown between sessions. You can spin up the full architecture on demand, verify edge-to-database workflows, and toggle off hourly-billed resources (`create_nat_gateway`, `create_rds`, `create_alb_asg`, `create_s3_cloudfront`) while keeping zero-cost VPC, S3, IAM, and SSM resources intact.

## Stack Overview

- **Network (`vpc.tf`)** VPC (`10.0.0.0/16`), 6 subnets across 2 Availability Zones (`map_public_ip_on_launch = false`), Internet Gateway, split per-AZ private application route tables, isolated database route table, single or HA NAT Gateway (`enable_ha_nat`), and `$0` Gateway S3 VPC Endpoint.
- **IAM & Secrets (`iam.tf`, `ssm.tf`)** EC2 instance role (`AmazonSSMManagedInstanceCore` + scoped S3, SSM, and `cloudwatch:PutMetricData` policy), and SSM Parameter Store `SecureString` parameters under `/<project_name>/<cw_environment>/`.
- **Security Groups (`security_groups.tf`)** ALB security group (`TCP 80` from `alb_ingress_cidrs` or AWS CloudFront origin-facing prefix list), EC2 security group (`TCP 8000` from ALB only, zero SSH), and RDS security group (`TCP 3306` from EC2 only, zero egress rules).
- **Storage & Database (`s3.tf`, `rds.tf`)** Encrypted S3 buckets with Block Public Access (`artifacts` with versioning, `frontend`, and `media` with CloudFront OAC policies), DB subnet group, `mysql8.4` parameter group enforcing `require_secure_transport = 1`, and Multi-AZ encrypted RDS MySQL (`db.t3.micro`, `20` to `50 GiB` gp3 autoscaling, 7-day automated backups).
- **Edge & CDN (`cloudfront.tf`)** CloudFront Origin Access Control, CloudFront Function rewriting extensionless SPA routes to `/index.html`, and CloudFront distribution routing `/files/*` to media S3, `/item*` and `/health*` to the ALB with `X-Origin-Verify`, and `/*` to frontend S3.
- **Compute HA (`alb_asg.tf`)** Application Load Balancer, target group (`/health` on port `8000`), IMDSv2 Launch Template downloading the AWS RDS CA bundle at boot (`https://truststore.pki.rds.amazonaws.com/<region>/<region>-bundle.pem`), and Auto Scaling Group (`2` to `4` instances, `60%` CPU target tracking).
- **Observability & RBAC (`observability.tf`)** CloudTrail audit trail with 90-day S3 log lifecycle, SNS alert topic, 4 CloudWatch alarms (RDS storage, CPU credits, ASG CPU, ALB 5XX), CloudWatch dashboard, and scoped IAM builder/auditor groups with explicit billing denials.

## Cost & Stage Toggles

| Variable | Default | Purpose |
| --- | --- | --- |
| `project_name` | `"bastionless-3tier"` | Lowercase prefix (`<= 20` chars) for AWS resource names and SSM paths. |
| `bucket_suffix` | `"example-suffix"` | Globally unique S3 suffix appended when bucket overrides are empty. |
| `aws_profile` | `""` | Optional AWS CLI profile name for provider authentication. |
| `artifacts_bucket_name` | `""` | Optional override for backend release artifacts S3 bucket. |
| `frontend_bucket_name` | `""` | Optional override for React SPA static frontend S3 bucket. |
| `media_bucket_name` | `""` | Optional override for uploaded media S3 bucket. |
| `logs_bucket_name` | `""` | Optional override for CloudTrail audit logs S3 bucket. |
| `origin_verify_secret` | `""` | Shared `X-Origin-Verify` header (`>= 24` chars when edge toggles are `true`). |
| `cors_origins` | `"http://localhost:3000"` | Comma-separated allowed CORS origins (update to issued `cloudfront_url`). |
| `create_nat_gateway` | `true` | Provision primary Elastic IP and NAT Gateway (hourly charge). |
| `enable_ha_nat` | `false` | Add secondary Elastic IP and NAT Gateway in AZ2 for AZ-independent NAT. |
| `create_rds` | `true` | Provision DB subnet group, parameter group, and RDS MySQL instance. |
| `rds_multi_az` | `true` | Enable Multi-AZ standby on RDS. |
| `create_alb_asg` | `true` | Provision ALB, Target Group, Launch Template, and Auto Scaling Group. |
| `restrict_alb_to_cloudfront` | `false` | Switch ALB ingress to the CloudFront origin-facing prefix list and enforce `X-Origin-Verify`. |
| `create_phase3_prereqs` | `false` | Provision frontend/media S3, IAM media permissions, SSM secret, OAC, and SPA rewrite function. |
| `create_s3_cloudfront` | `false` | Provision CloudFront distribution and S3 OAC bucket policies. |
| `alb_origin_domain_name` | `""` | Fallback ALB DNS name so CloudFront stays valid when `create_alb_asg = false`. |
| `cloudfront_price_class` | `"PriceClass_200"` | CloudFront distribution price class. |
| `create_observability` | `false` | Provision CloudTrail, logs bucket, SNS, 4 Alarms, Dashboard, `PutMetricData`, and IAM RBAC. |
| `logs_expiration_days` | `90` | CloudTrail log lifecycle expiration (`30` to `90` days). |
| `cw_namespace` | `"Bastionless3Tier/API"` | Custom metrics namespace for backend API. |
| `cw_environment` | `"prod"` | `Environment` tag and custom metrics dimension value. |
| `alert_email` | `""` | Optional email address subscribed to the SNS alert topic. |
| `alb_arn_suffix` | `""` | Optional fallback ALB ARN suffix when `create_alb_asg = false`. |

## Usage (PowerShell)

```powershell
Copy-Item terraform.tfvars.example terraform.tfvars
# Set bucket_suffix in terraform.tfvars to a globally unique lowercase value
$env:TF_VAR_db_password = "YOUR_STRONG_PASSWORD"
$env:TF_VAR_origin_verify_secret = "YOUR_AT_LEAST_24_CHAR_ORIGIN_VERIFY_SECRET"

terraform init
terraform validate
terraform plan
terraform apply
```

After CloudFront outputs `cloudfront_url`, update `cors_origins` in `terraform.tfvars` to that `https://<cloudfront-domain>` URL and run `terraform apply`.

### Session Teardown (Pause Hourly Burn)

Set the hourly and distribution toggles to `false` to destroy NAT, RDS, ALB, ASG, and CloudFront while keeping the VPC, S3 buckets, IAM roles, SSM parameters, OAC, and CloudFront Function intact at `$0/hour`.

```powershell
terraform apply `
  -var="create_nat_gateway=false" `
  -var="enable_ha_nat=false" `
  -var="create_rds=false" `
  -var="create_alb_asg=false" `
  -var="create_s3_cloudfront=false"
```
