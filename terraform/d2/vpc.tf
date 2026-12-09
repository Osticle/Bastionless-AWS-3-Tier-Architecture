resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  instance_tenancy     = "default"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-vpc"
  }
}

resource "aws_subnet" "public_az1" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidrs[0]
  availability_zone       = var.az1
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-public-az1"
  }
}

resource "aws_subnet" "public_az2" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnet_cidrs[1]
  availability_zone       = var.az2
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-public-az2"
  }
}

resource "aws_subnet" "private_app_az1" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.private_app_subnet_cidrs[0]
  availability_zone       = var.az1
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-app-az1"
  }
}

resource "aws_subnet" "private_app_az2" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.private_app_subnet_cidrs[1]
  availability_zone       = var.az2
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-app-az2"
  }
}

resource "aws_subnet" "private_db_az1" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.private_db_subnet_cidrs[0]
  availability_zone       = var.az1
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-db-az1"
  }
}

resource "aws_subnet" "private_db_az2" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.private_db_subnet_cidrs[1]
  availability_zone       = var.az2
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-db-az2"
  }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project_name}-igw"
  }
}

resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project_name}-public-rt"
  }
}

resource "aws_route" "public_default_igw" {
  route_table_id         = aws_route_table.public_rt.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.igw.id
}

resource "aws_route_table_association" "public_az1" {
  subnet_id      = aws_subnet.public_az1.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_route_table_association" "public_az2" {
  subnet_id      = aws_subnet.public_az2.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_eip" "nat" {
  count = var.create_nat_gateway ? 1 : 0

  domain = "vpc"

  tags = {
    Name = "${var.project_name}-eip"
  }
}

resource "aws_nat_gateway" "nat_gw" {
  count = var.create_nat_gateway ? 1 : 0

  allocation_id     = aws_eip.nat[0].id
  subnet_id         = aws_subnet.public_az1.id
  connectivity_type = "public"

  tags = {
    Name = "${var.project_name}-nat-gw"
  }

  depends_on = [aws_internet_gateway.igw]
}

resource "aws_eip" "nat_az2" {
  count = var.create_nat_gateway && var.enable_ha_nat ? 1 : 0

  domain = "vpc"

  tags = {
    Name = "${var.project_name}-eip-az2"
  }
}

resource "aws_nat_gateway" "nat_gw_az2" {
  count = var.create_nat_gateway && var.enable_ha_nat ? 1 : 0

  allocation_id     = aws_eip.nat_az2[0].id
  subnet_id         = aws_subnet.public_az2.id
  connectivity_type = "public"

  tags = {
    Name = "${var.project_name}-nat-gw-az2"
  }

  depends_on = [aws_internet_gateway.igw]
}

resource "aws_route_table" "private_app_az1" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project_name}-private-app-rt-az1"
  }
}

resource "aws_route_table" "private_app_az2" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project_name}-private-app-rt-az2"
  }
}

resource "aws_route" "private_app_az1_nat" {
  count = var.create_nat_gateway ? 1 : 0

  route_table_id         = aws_route_table.private_app_az1.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.nat_gw[0].id
}

resource "aws_route" "private_app_az2_nat" {
  count = var.create_nat_gateway ? 1 : 0

  route_table_id         = aws_route_table.private_app_az2.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = var.enable_ha_nat ? aws_nat_gateway.nat_gw_az2[0].id : aws_nat_gateway.nat_gw[0].id
}

resource "aws_route_table_association" "private_app_az1" {
  subnet_id      = aws_subnet.private_app_az1.id
  route_table_id = aws_route_table.private_app_az1.id
}

resource "aws_route_table_association" "private_app_az2" {
  subnet_id      = aws_subnet.private_app_az2.id
  route_table_id = aws_route_table.private_app_az2.id
}

resource "aws_route_table" "private_db_rt" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project_name}-private-db-rt"
  }
}

resource "aws_route_table_association" "private_db_az1" {
  subnet_id      = aws_subnet.private_db_az1.id
  route_table_id = aws_route_table.private_db_rt.id
}

resource "aws_route_table_association" "private_db_az2" {
  subnet_id      = aws_subnet.private_db_az2.id
  route_table_id = aws_route_table.private_db_rt.id
}

resource "aws_vpc_endpoint" "s3_endpoint" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids = [
    aws_route_table.private_app_az1.id,
    aws_route_table.private_app_az2.id,
  ]

  tags = {
    Name = "${var.project_name}-s3-endpoint"
  }
}
