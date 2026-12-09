resource "aws_db_subnet_group" "db_subnet_group" {
  count = var.create_vpc && var.create_private_db_subnets && var.create_rds ? 1 : 0

  name        = "${var.project_name}-db-subnet-group"
  description = "DB subnet group for RDS across 2 AZs"
  subnet_ids = [
    aws_subnet.private_db_az1[0].id,
    aws_subnet.private_db_az2[0].id,
  ]

  tags = {
    Name = "${var.project_name}-db-subnet-group"
  }
}

resource "aws_db_instance" "rds" {
  count = var.create_vpc && var.create_private_db_subnets && var.create_rds_sg && var.create_rds ? 1 : 0

  identifier              = "${var.project_name}-rds"
  engine                  = "mysql"
  engine_version          = var.rds_engine_version
  instance_class          = var.rds_instance_class
  allocated_storage       = var.rds_allocated_storage
  storage_type            = "gp3"
  storage_encrypted       = false
  multi_az                = var.rds_multi_az
  publicly_accessible     = false
  db_name                 = var.db_name
  username                = var.db_username
  password                = var.db_password
  db_subnet_group_name    = aws_db_subnet_group.db_subnet_group[0].name
  vpc_security_group_ids  = [aws_security_group.rds_sg[0].id]
  backup_retention_period = 0
  skip_final_snapshot     = true
  deletion_protection     = false

  tags = {
    Name = "${var.project_name}-rds"
  }
}
