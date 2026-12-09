resource "aws_db_subnet_group" "db_subnet_group" {
  count = var.create_rds ? 1 : 0

  name        = "${var.project_name}-db-subnet-group"
  description = "DB subnet group for RDS across 2 AZs"
  subnet_ids = [
    aws_subnet.private_db_az1.id,
    aws_subnet.private_db_az2.id,
  ]

  tags = {
    Name = "${var.project_name}-db-subnet-group"
  }
}

resource "aws_db_parameter_group" "mysql84_params" {
  count = var.create_rds ? 1 : 0

  name        = "${var.project_name}-mysql84-params"
  family      = "mysql8.4"
  description = "Enforce TLS transport for MySQL 8.4 RDS"

  parameter {
    name  = "require_secure_transport"
    value = "1"
  }

  tags = {
    Name = "${var.project_name}-mysql84-params"
  }

  lifecycle {
    ignore_changes = [description]
  }
}

resource "aws_db_instance" "rds" {
  count = var.create_rds ? 1 : 0

  identifier                   = "${var.project_name}-rds"
  engine                       = "mysql"
  engine_version               = var.rds_engine_version
  instance_class               = var.rds_instance_class
  allocated_storage            = var.rds_allocated_storage
  max_allocated_storage        = var.rds_max_allocated_storage
  storage_type                 = "gp3"
  storage_encrypted            = true
  multi_az                     = var.rds_multi_az
  publicly_accessible          = false
  db_name                      = var.db_name
  username                     = var.db_username
  password                     = var.db_password
  db_subnet_group_name         = aws_db_subnet_group.db_subnet_group[0].name
  parameter_group_name         = aws_db_parameter_group.mysql84_params[0].name
  vpc_security_group_ids       = [aws_security_group.rds_sg.id]
  backup_retention_period      = var.rds_backup_retention_period
  backup_window                = var.rds_backup_window
  maintenance_window           = var.rds_maintenance_window
  copy_tags_to_snapshot        = true
  auto_minor_version_upgrade   = true
  deletion_protection          = false
  performance_insights_enabled = false
  monitoring_interval          = var.rds_monitoring_interval
  monitoring_role_arn          = var.rds_monitoring_interval > 0 ? var.rds_monitoring_role_arn : null
  skip_final_snapshot          = true

  tags = {
    Name = "${var.project_name}-rds"
  }
}
