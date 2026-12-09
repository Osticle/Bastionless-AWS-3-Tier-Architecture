# --- EC2 Security Group (Zero inbound, all IPv4 outbound) ---
resource "aws_security_group" "ec2_sg" {
  count = var.create_vpc && var.create_ec2_sg ? 1 : 0

  name        = "${var.project_name}-ec2-sg"
  description = "Security group for baseline web server (SSM access, no SSH)"
  vpc_id      = aws_vpc.main[0].id

  tags = {
    Name = "${var.project_name}-ec2-sg"
  }
}

resource "aws_vpc_security_group_egress_rule" "ec2_sg_all_outbound" {
  count = var.create_vpc && var.create_ec2_sg ? 1 : 0

  security_group_id = aws_security_group.ec2_sg[0].id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# --- RDS Security Group (TCP 3306 from EC2 security group only, all IPv4 outbound) ---
resource "aws_security_group" "rds_sg" {
  count = var.create_vpc && var.create_rds_sg ? 1 : 0

  name        = "${var.project_name}-rds-sg"
  description = "Allow MySQL 3306 from EC2 security group only"
  vpc_id      = aws_vpc.main[0].id

  tags = {
    Name = "${var.project_name}-rds-sg"
  }
}

resource "aws_vpc_security_group_ingress_rule" "rds_sg_mysql_from_ec2" {
  count = var.create_vpc && var.create_ec2_sg && var.create_rds_sg ? 1 : 0

  security_group_id            = aws_security_group.rds_sg[0].id
  description                  = "Allow MySQL 3306 from EC2 security group only"
  ip_protocol                  = "tcp"
  from_port                    = 3306
  to_port                      = 3306
  referenced_security_group_id = aws_security_group.ec2_sg[0].id
}

resource "aws_vpc_security_group_egress_rule" "rds_sg_all_outbound" {
  count = var.create_vpc && var.create_rds_sg ? 1 : 0

  security_group_id = aws_security_group.rds_sg[0].id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}
