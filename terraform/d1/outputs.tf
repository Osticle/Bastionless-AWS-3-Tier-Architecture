output "vpc_id" {
  description = "ID of the baseline VPC if created."
  value       = var.create_vpc ? aws_vpc.main[0].id : null
}

output "public_subnet_ids" {
  description = "IDs of the AZ1 and AZ2 public subnets."
  value = var.create_vpc && var.create_public_subnets ? [
    aws_subnet.public_az1[0].id,
    aws_subnet.public_az2[0].id,
  ] : []
}

output "private_app_subnet_ids" {
  description = "IDs of the AZ1 and AZ2 private application subnets."
  value = var.create_vpc && var.create_private_app_subnets ? [
    aws_subnet.private_app_az1[0].id,
    aws_subnet.private_app_az2[0].id,
  ] : []
}

output "private_db_subnet_ids" {
  description = "IDs of the AZ1 and AZ2 private database subnets."
  value = var.create_vpc && var.create_private_db_subnets ? [
    aws_subnet.private_db_az1[0].id,
    aws_subnet.private_db_az2[0].id,
  ] : []
}

output "nat_gateway_public_ip" {
  description = "Public Elastic IP of the NAT Gateway if created."
  value       = var.create_vpc && var.create_public_subnets && var.create_nat_gateway ? aws_eip.nat[0].public_ip : null
}

output "ec2_instance_id" {
  description = "Instance ID of the baseline EC2 web server if created."
  value       = length(aws_instance.webserver_az1) > 0 ? aws_instance.webserver_az1[0].id : null
}

output "ec2_private_ip" {
  description = "Private IP of the baseline EC2 web server if created."
  value       = length(aws_instance.webserver_az1) > 0 ? aws_instance.webserver_az1[0].private_ip : null
}

output "rds_endpoint" {
  description = "Connection endpoint of the RDS instance if created."
  value       = length(aws_db_instance.rds) > 0 ? aws_db_instance.rds[0].endpoint : null
}
