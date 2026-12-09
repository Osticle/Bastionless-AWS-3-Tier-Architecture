# Baseline Lab Provisioning Template (`terraform/d1/`)

This folder provides the Phase 1 baseline lab provisioning template (`ap-southeast-1`) for FinOps cost control. Every hourly-billed resource (`create_nat_gateway`, `create_ec2`, `create_rds`) defaults to `false` so you can provision only the network, compute, or database slice needed for a test session and tear it down immediately afterward.

## 1. Granular Resource Control via Variables

Preview the `$0/hour` network, IAM, and security group baseline in PowerShell.

```powershell
Copy-Item terraform.tfvars.example terraform.tfvars
terraform init
terraform plan
```

Provision the EC2 web server and NAT Gateway without RDS.

```powershell
terraform apply -var="create_nat_gateway=true" -var="create_ec2=true"
```

Include Multi-AZ RDS MySQL by passing the master password through an environment variable instead of a tracked file.

```powershell
$env:TF_VAR_db_password = "YOUR_SECURE_PASSWORD"
terraform apply -var="create_rds=true" -var="rds_multi_az=true"
```

Tear down hourly resources back to `$0/hour` when your session ends.

```powershell
terraform destroy
```

## 2. Single-Resource Control via `-target` (PowerShell)

Use `-target` when you want to provision or update one specific resource.

```powershell
# Deploy only the baseline VPC
terraform apply -target=aws_vpc.main

# Deploy only the AZ1 public subnet
terraform apply -target=aws_subnet.public_az1

# Deploy only the EC2 and RDS security groups
terraform apply -target=aws_security_group.ec2_sg -target=aws_security_group.rds_sg

# Deploy only the AZ1 web server (auto-resolves its required dependencies)
terraform apply -var="create_ec2=true" -target=aws_instance.webserver_az1
```

## 3. Production Hardening Upgrades

The Phase 1 template intentionally omits encryption at rest, automated backups, ALB/ASG scaling, CloudFront OAC, and CloudWatch alarms to keep baseline inspection minimal. Use [`terraform/d2/`](../d2/README.md) for the hardened Multi-AZ stack (`storage_encrypted = true`, `backup_retention_period = 7`, `require_secure_transport = 1`, `map_public_ip_on_launch = false`, IMDSv2, ALB/ASG, CloudFront OAC, and observability).
