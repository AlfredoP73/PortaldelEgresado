# =============================================================================
# Capa de Red Multi-AZ (VPC, 6 Subredes, IGW, NAT Gateway y Security Groups)
# =============================================================================

data "aws_caller_identity" "current" {}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${var.project_name}_vpc"
  }
}

# --- Subredes Públicas (ALB + NAT Gateway) ---
resource "aws_subnet" "public" {
  count                   = length(var.public_subnets)
  vpc_id                  = aws_vpc.main.id
  cidr_block              = var.public_subnets[count.index]
  availability_zone       = var.azs[count.index]
  map_public_ip_on_launch = true

  tags = {
    Name = "${var.project_name}_sub_front_${count.index == 0 ? "a" : "b"}"
    Tier = "public"
  }
}

# --- Subredes Privadas de Aplicación (Tareas ECS Fargate) ---
resource "aws_subnet" "app_private" {
  count             = length(var.app_private_subnets)
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.app_private_subnets[count.index]
  availability_zone = var.azs[count.index]

  tags = {
    Name = "${var.project_name}_sub_back_${count.index == 0 ? "a" : "b"}"
    Tier = "private-app"
  }
}

# --- Subredes Privadas de Datos (RDS Multi-AZ + EC2 portal_data) ---
resource "aws_subnet" "data_private" {
  count             = length(var.data_private_subnets)
  vpc_id            = aws_vpc.main.id
  cidr_block        = var.data_private_subnets[count.index]
  availability_zone = var.azs[count.index]

  tags = {
    Name = "${var.project_name}_sub_data_${count.index == 0 ? "a" : "b"}"
    Tier = "private-data"
  }
}

# --- Internet Gateway y Tabla de Rutas Pública ---
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${var.project_name}_igw"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "${var.project_name}_rt_pub"
  }
}

resource "aws_route_table_association" "public" {
  count          = length(aws_subnet.public)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# --- NAT Gateway Compartido (Salida segura para subredes privadas) ---
resource "aws_eip" "nat" {
  count  = var.enable_nat_gateway ? 1 : 0
  domain = "vpc"

  tags = {
    Name = "${var.project_name}_nat_eip"
  }

  depends_on = [aws_internet_gateway.main]
}

resource "aws_nat_gateway" "main" {
  count         = var.enable_nat_gateway ? 1 : 0
  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public[0].id

  tags = {
    Name = "${var.project_name}_nat_gw"
  }

  depends_on = [aws_internet_gateway.main]
}

resource "aws_route_table" "private" {
  count  = length(var.azs)
  vpc_id = aws_vpc.main.id

  dynamic "route" {
    for_each = var.enable_nat_gateway ? [1] : []
    content {
      cidr_block     = "0.0.0.0/0"
      nat_gateway_id = aws_nat_gateway.main[0].id
    }
  }

  tags = {
    Name = "${var.project_name}_rt_priv_${count.index == 0 ? "a" : "b"}"
  }
}

resource "aws_route_table_association" "app_private" {
  count          = length(aws_subnet.app_private)
  subnet_id      = aws_subnet.app_private[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

resource "aws_route_table_association" "data_private" {
  count          = length(aws_subnet.data_private)
  subnet_id      = aws_subnet.data_private[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

# =============================================================================
# Security Groups en Cascada (Principio de Mínimo Privilegio)
# Internet -> sg_alb_api (80) -> sg_ecs_tasks (8000) -> sg_rds (5432) / sg_data (5672, 3100)
# =============================================================================

resource "aws_security_group" "alb_api" {
  name        = "sg_alb_api"
  description = "ALB Publico Ingress HTTP"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP publico desde Internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Salida libre hacia targets"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "sg_alb_api" }
}

resource "aws_security_group" "ecs_tasks" {
  name        = "sg_ecs_tasks"
  description = "ECS Fargate Microservicios (puerto 8000 solo desde ALB e interno)"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "Trafico API desde ALB"
    from_port       = 8000
    to_port         = 8000
    protocol        = "tcp"
    security_groups = [aws_security_group.alb_api.id]
  }

  ingress {
    description = "Comunicacion interna entre tareas ECS"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    self        = true
  }

  egress {
    description = "Salida libre (RDS, RabbitMQ, ECR, Groq API)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "sg_ecs_tasks" }
}

resource "aws_security_group" "data_ec2" {
  name        = "sg_data"
  description = "EC2 Data, Observabilidad (Grafana/Loki), RabbitMQ y Agente GitOps"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "RabbitMQ AMQP desde ECS"
    from_port       = 5672
    to_port         = 5672
    protocol        = "tcp"
    security_groups = [aws_security_group.ecs_tasks.id]
  }

  ingress {
    description     = "Loki Logs desde ECS"
    from_port       = 3100
    to_port         = 3100
    protocol        = "tcp"
    security_groups = [aws_security_group.ecs_tasks.id]
  }

  egress {
    description = "Salida libre (SSM, GitHub, Docker Hub, ECR, RDS)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "sg_data" }
}

resource "aws_security_group" "rds" {
  name        = "sg_rds"
  description = "Amazon RDS PostgreSQL (solo accesible desde ECS y portal_data)"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "PostgreSQL desde ECS Fargate"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.ecs_tasks.id]
  }

  ingress {
    description     = "PostgreSQL desde EC2 portal_data (init.sql)"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.data_ec2.id]
  }

  egress {
    description = "Salida estandar"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "sg_rds" }
}
