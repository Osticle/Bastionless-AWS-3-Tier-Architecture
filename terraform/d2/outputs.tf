output "vpc_id" {
  description = "ID of the application VPC."
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "IDs of the AZ1 and AZ2 public subnets."
  value = [
    aws_subnet.public_az1.id,
    aws_subnet.public_az2.id,
  ]
}

output "private_app_subnet_ids" {
  description = "IDs of the AZ1 and AZ2 private application subnets."
  value = [
    aws_subnet.private_app_az1.id,
    aws_subnet.private_app_az2.id,
  ]
}

output "private_db_subnet_ids" {
  description = "IDs of the AZ1 and AZ2 private database subnets."
  value = [
    aws_subnet.private_db_az1.id,
    aws_subnet.private_db_az2.id,
  ]
}

output "nat_gateway_public_ip" {
  description = "Public Elastic IP of the primary NAT Gateway if created."
  value       = try(aws_eip.nat[0].public_ip, null)
}

output "nat_gateway_az2_public_ip" {
  description = "Public Elastic IP of the AZ2 NAT Gateway if enable_ha_nat is true."
  value       = try(aws_eip.nat_az2[0].public_ip, null)
}

output "s3_vpc_endpoint_id" {
  description = "ID of the S3 Gateway VPC Endpoint."
  value       = aws_vpc_endpoint.s3_endpoint.id
}

output "artifacts_bucket_name" {
  description = "Name of the artifacts S3 bucket."
  value       = aws_s3_bucket.artifacts.id
}

output "ssm_db_password_parameter" {
  description = "SSM Parameter Store path for the RDS master password."
  value       = aws_ssm_parameter.db_password.name
}

output "rds_endpoint" {
  description = "Connection endpoint (host:port) of the RDS instance if created."
  value       = try(aws_db_instance.rds[0].endpoint, null)
}

output "rds_address" {
  description = "Hostname of the RDS instance if created."
  value       = try(aws_db_instance.rds[0].address, null)
}

output "alb_dns_name" {
  description = "DNS name of the Application Load Balancer if created."
  value       = try(aws_lb.app_alb[0].dns_name, null)
}

output "alb_url" {
  description = "HTTP base URL of the Application Load Balancer if created."
  value       = try("http://${aws_lb.app_alb[0].dns_name}", null)
}

output "target_group_arn" {
  description = "ARN of the ALB target group if created."
  value       = try(aws_lb_target_group.app_tg[0].arn, null)
}

output "asg_name" {
  description = "Name of the Auto Scaling Group if created."
  value       = try(aws_autoscaling_group.backend[0].name, null)
}

output "frontend_bucket_name" {
  description = "Name of the frontend S3 bucket if created."
  value       = try(aws_s3_bucket.frontend[0].id, null)
}

output "media_bucket_name" {
  description = "Name of the media S3 bucket if created."
  value       = try(aws_s3_bucket.media[0].id, null)
}

output "cloudfront_oac_id" {
  description = "ID of the CloudFront Origin Access Control if created."
  value       = try(aws_cloudfront_origin_access_control.oac[0].id, null)
}

output "cloudfront_spa_function_arn" {
  description = "ARN of the SPA rewrite CloudFront Function if created."
  value       = try(aws_cloudfront_function.spa_rewrite[0].arn, null)
}

output "cloudfront_distribution_id" {
  description = "ID of the CloudFront distribution if created."
  value       = try(aws_cloudfront_distribution.main[0].id, null)
}

output "cloudfront_domain_name" {
  description = "Domain name of the CloudFront distribution if created."
  value       = try(aws_cloudfront_distribution.main[0].domain_name, null)
}

output "cloudfront_url" {
  description = "HTTPS base URL of the CloudFront distribution if created."
  value       = try("https://${aws_cloudfront_distribution.main[0].domain_name}", null)
}

output "logs_bucket_name" {
  description = "Name of the CloudTrail S3 logs bucket if created."
  value       = try(aws_s3_bucket.logs[0].id, null)
}

output "cloudtrail_arn" {
  description = "ARN of the CloudTrail trail if created."
  value       = try(aws_cloudtrail.main[0].arn, null)
}

output "alert_topic_arn" {
  description = "ARN of the SNS alert topic if created."
  value       = try(aws_sns_topic.alert_topic[0].arn, null)
}

output "cloudwatch_dashboard_name" {
  description = "Name of the CloudWatch dashboard if created."
  value       = try(aws_cloudwatch_dashboard.main[0].dashboard_name, null)
}
