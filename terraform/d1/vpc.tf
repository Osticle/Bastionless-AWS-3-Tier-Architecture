resource "aws_vpc" "main" {
  count = var.create_vpc ? 1 : 0

  cidr_block           = var.vpc_cidr
  instance_tenancy     = "default"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}-vpc"
  }
}

# --- Public Subnets ---
resource "aws_subnet" "public_az1" {
  count = var.create_vpc && var.create_public_subnets ? 1 : 0

  vpc_id                  = aws_vpc.main[0].id
  cidr_block              = var.public_subnet_cidrs[0]
  availability_zone       = var.az1
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.project_name}-public-az1"
  }
}

resource "aws_subnet" "public_az2" {
  count = var.create_vpc && var.create_public_subnets ? 1 : 0

  vpc_id                  = aws_vpc.main[0].id
  cidr_block              = var.public_subnet_cidrs[1]
  availability_zone       = var.az2
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.project_name}-public-az2"
  }
}

# --- Private App Subnets ---
resource "aws_subnet" "private_app_az1" {
  count = var.create_vpc && var.create_private_app_subnets ? 1 : 0

  vpc_id                  = aws_vpc.main[0].id
  cidr_block              = var.private_app_subnet_cidrs[0]
  availability_zone       = var.az1
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-app-az1"
  }
}

resource "aws_subnet" "private_app_az2" {
  count = var.create_vpc && var.create_private_app_subnets ? 1 : 0

  vpc_id                  = aws_vpc.main[0].id
  cidr_block              = var.private_app_subnet_cidrs[1]
  availability_zone       = var.az2
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-app-az2"
  }
}

# --- Private DB Subnets ---
resource "aws_subnet" "private_db_az1" {
  count = var.create_vpc && var.create_private_db_subnets ? 1 : 0

  vpc_id                  = aws_vpc.main[0].id
  cidr_block              = var.private_db_subnet_cidrs[0]
  availability_zone       = var.az1
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-db-az1"
  }
}

resource "aws_subnet" "private_db_az2" {
  count = var.create_vpc && var.create_private_db_subnets ? 1 : 0

  vpc_id                  = aws_vpc.main[0].id
  cidr_block              = var.private_db_subnet_cidrs[1]
  availability_zone       = var.az2
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.project_name}-private-db-az2"
  }
}

# --- Internet Gateway & Public Route Table ---
resource "aws_internet_gateway" "igw" {
  count = var.create_vpc && var.create_igw ? 1 : 0

  vpc_id = aws_vpc.main[0].id

  tags = {
    Name = "${var.project_name}-igw"
  }
}

resource "aws_route_table" "public_rt" {
  count = var.create_vpc && var.create_public_subnets ? 1 : 0

  vpc_id = aws_vpc.main[0].id

  tags = {
    Name = "${var.project_name}-public-rt"
  }
}

resource "aws_route" "public_default_igw" {
  count = var.create_vpc && var.create_public_subnets && var.create_igw ? 1 : 0

  route_table_id         = aws_route_table.public_rt[0].id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.igw[0].id
}

resource "aws_route_table_association" "public_az1" {
  count = var.create_vpc && var.create_public_subnets ? 1 : 0

  subnet_id      = aws_subnet.public_az1[0].id
  route_table_id = aws_route_table.public_rt[0].id
}

resource "aws_route_table_association" "public_az2" {
  count = var.create_vpc && var.create_public_subnets ? 1 : 0

  subnet_id      = aws_subnet.public_az2[0].id
  route_table_id = aws_route_table.public_rt[0].id
}

# --- NAT Gateway, Elastic IP & Private App Route Table ---
resource "aws_eip" "nat" {
  count = var.create_vpc && var.create_public_subnets && var.create_nat_gateway ? 1 : 0

  domain = "vpc"

  tags = {
    Name = "${var.project_name}-eip"
  }
}

resource "aws_nat_gateway" "nat_gw" {
  count = var.create_vpc && var.create_public_subnets && var.create_nat_gateway ? 1 : 0

  allocation_id     = aws_eip.nat[0].id
  subnet_id         = aws_subnet.public_az1[0].id
  connectivity_type = "public"

  tags = {
    Name = "${var.project_name}-nat-gw"
  }

  depends_on = [aws_internet_gateway.igw]
}

resource "aws_route_table" "private_app_rt" {
  count = var.create_vpc && var.create_private_app_subnets ? 1 : 0

  vpc_id = aws_vpc.main[0].id

  tags = {
    Name = "${var.project_name}-private-app-rt"
  }
}

resource "aws_route" "private_app_nat" {
  count = var.create_vpc && var.create_public_subnets && var.create_private_app_subnets && var.create_nat_gateway ? 1 : 0

  route_table_id         = aws_route_table.private_app_rt[0].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.nat_gw[0].id
}

resource "aws_route_table_association" "private_app_az1" {
  count = var.create_vpc && var.create_private_app_subnets ? 1 : 0

  subnet_id      = aws_subnet.private_app_az1[0].id
  route_table_id = aws_route_table.private_app_rt[0].id
}

resource "aws_route_table_association" "private_app_az2" {
  count = var.create_vpc && var.create_private_app_subnets ? 1 : 0

  subnet_id      = aws_subnet.private_app_az2[0].id
  route_table_id = aws_route_table.private_app_rt[0].id
}

# --- Isolated Private DB Route Table ---
resource "aws_route_table" "private_db_rt" {
  count = var.create_vpc && var.create_private_db_subnets ? 1 : 0

  vpc_id = aws_vpc.main[0].id

  tags = {
    Name = "${var.project_name}-private-db-rt"
  }
}

resource "aws_route_table_association" "private_db_az1" {
  count = var.create_vpc && var.create_private_db_subnets ? 1 : 0

  subnet_id      = aws_subnet.private_db_az1[0].id
  route_table_id = aws_route_table.private_db_rt[0].id
}

resource "aws_route_table_association" "private_db_az2" {
  count = var.create_vpc && var.create_private_db_subnets ? 1 : 0

  subnet_id      = aws_subnet.private_db_az2[0].id
  route_table_id = aws_route_table.private_db_rt[0].id
}
