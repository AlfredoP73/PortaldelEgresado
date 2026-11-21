# =============================================================================
# Orquestación de Contenedores — Amazon ECS Fargate + CloudWatch + Auto Scaling
# =============================================================================

# --- Rol IAM Condicional (Reutiliza LabRole en AWS Academy; lo crea en cuenta propia) ---
resource "aws_iam_role" "ecs_task_execution" {
  count = var.task_execution_role_arn == "" ? 1 : 0
  name  = "${var.project_name}-ecs-task-exec-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ecs_task_execution" {
  count      = var.task_execution_role_arn == "" ? 1 : 0
  role       = aws_iam_role.ecs_task_execution[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

locals {
  effective_execution_role_arn = var.task_execution_role_arn != "" ? var.task_execution_role_arn : aws_iam_role.ecs_task_execution[0].arn
  effective_task_role_arn      = var.task_role_arn != "" ? var.task_role_arn : local.effective_execution_role_arn

  alb_url      = "http://${aws_lb.api.dns_name}"
  frontend_url = "http://${aws_s3_bucket_website_configuration.frontend.website_endpoint}"
  rds_host     = aws_db_instance.main.address
  data_ip      = aws_instance.portal_data.private_ip

  cors_origins_csv = join(",", concat([local.frontend_url], var.extra_cors_origins))

  # Variables de entorno declarativas por microservicio
  service_envs = {
    auth = [
      { name = "DATABASE_URL", value = "postgresql://${var.db_username}:${var.db_password}@${local.rds_host}:5432/auth_db" },
      { name = "SECRET_KEY", value = var.jwt_secret_key },
      { name = "ALGORITHM", value = "HS256" },
      { name = "ACCESS_TOKEN_EXPIRE_MINUTES", value = "30" },
      { name = "FRONTEND_URL", value = local.frontend_url },
      { name = "CORS_ORIGINS", value = local.cors_origins_csv },
      { name = "GRADUATES_URL", value = local.alb_url },
      { name = "SMTP_HOST", value = var.smtp_host },
      { name = "SMTP_PORT", value = var.smtp_port },
      { name = "SMTP_USER", value = var.smtp_user },
      { name = "SMTP_PASS", value = var.smtp_pass },
      { name = "SMTP_FROM_EMAIL", value = var.smtp_from_email },
      { name = "GRADUATES_HEALTH_URL", value = "${local.alb_url}/api/internal/graduates" },
      { name = "COMPANIES_HEALTH_URL", value = "${local.alb_url}/api/internal/jobs" },
      { name = "MATCHMAKING_HEALTH_URL", value = "${local.alb_url}/health" },
      { name = "DASHBOARD_HEALTH_URL", value = "${local.alb_url}/" }
    ]

    companies = [
      { name = "DATABASE_URL", value = "postgresql://${var.db_username}:${var.db_password}@${local.rds_host}:5432/companies_db" },
      { name = "SECRET_KEY", value = var.jwt_secret_key },
      { name = "ALGORITHM", value = "HS256" },
      { name = "ACCESS_TOKEN_EXPIRE_MINUTES", value = "30" },
      { name = "CORS_ORIGINS", value = local.cors_origins_csv },
      { name = "MATCHMAKING_URL", value = local.alb_url },
      { name = "MATCHMAKING_INTERNAL_TOKEN", value = var.internal_api_token },
      { name = "RABBITMQ_URL", value = "amqp://guest:guest@${local.data_ip}:5672/" },
      { name = "AUTH_URL", value = local.alb_url },
      { name = "GRADUATES_URL", value = local.alb_url },
      { name = "GROQ_API_KEY", value = var.groq_api_key },
      { name = "GROQ_MODEL", value = var.groq_model },
      { name = "GROQ_FAST_MODEL", value = var.groq_fast_model }
    ]

    graduates = [
      { name = "DATABASE_URL", value = "postgresql://${var.db_username}:${var.db_password}@${local.rds_host}:5432/graduates_db" },
      { name = "SECRET_KEY", value = var.jwt_secret_key },
      { name = "ALGORITHM", value = "HS256" },
      { name = "ACCESS_TOKEN_EXPIRE_MINUTES", value = "30" },
      { name = "CORS_ORIGINS", value = local.cors_origins_csv },
      { name = "MATCHMAKING_URL", value = local.alb_url },
      { name = "MATCHMAKING_INTERNAL_TOKEN", value = var.internal_api_token },
      { name = "RABBITMQ_URL", value = "amqp://guest:guest@${local.data_ip}:5672/" },
      { name = "AUTH_URL", value = local.alb_url },
      { name = "COMPANIES_URL", value = local.alb_url },
      { name = "MINIO_BUCKET_NAME", value = local.bucket_cvs_name },
      { name = "S3_BUCKET_CVS", value = local.bucket_cvs_name },
      { name = "S3_BUCKET_AVATARS", value = local.bucket_avatars_name },
      { name = "AWS_DEFAULT_REGION", value = var.aws_region },
      { name = "GROQ_API_KEY", value = var.groq_api_key },
      { name = "GROQ_MODEL", value = var.groq_model },
      { name = "GROQ_FAST_MODEL", value = var.groq_fast_model }
    ]

    matchmaking = [
      { name = "DATABASE_URL", value = "postgresql://${var.db_username}:${var.db_password}@${local.rds_host}:5432/matchmaking_db" },
      { name = "SECRET_KEY", value = var.jwt_secret_key },
      { name = "ALGORITHM", value = "HS256" },
      { name = "ACCESS_TOKEN_EXPIRE_MINUTES", value = "30" },
      { name = "CORS_ORIGINS", value = local.cors_origins_csv },
      { name = "MATCHMAKING_INTERNAL_TOKEN", value = var.internal_api_token },
      { name = "RABBITMQ_URL", value = "amqp://guest:guest@${local.data_ip}:5672/" },
      { name = "AUTH_URL", value = local.alb_url },
      { name = "COMPANIES_URL", value = local.alb_url },
      { name = "GRADUATES_URL", value = local.alb_url },
      { name = "GROQ_API_KEY", value = var.groq_api_key },
      { name = "GROQ_MODEL", value = var.groq_model },
      { name = "GROQ_FAST_MODEL", value = var.groq_fast_model }
    ]

    dashboard = [
      { name = "DATABASE_URL", value = "postgresql://${var.db_username}:${var.db_password}@${local.rds_host}:5432/auth_db" },
      { name = "SECRET_KEY", value = var.jwt_secret_key },
      { name = "ALGORITHM", value = "HS256" },
      { name = "ACCESS_TOKEN_EXPIRE_MINUTES", value = "30" },
      { name = "CORS_ORIGINS", value = local.cors_origins_csv },
      { name = "AUTH_URL", value = local.alb_url },
      { name = "GRADUATES_URL", value = local.alb_url },
      { name = "COMPANIES_URL", value = local.alb_url },
      { name = "GROQ_API_KEY", value = var.groq_api_key },
      { name = "GROQ_MODEL", value = var.groq_model },
      { name = "GROQ_FAST_MODEL", value = var.groq_fast_model }
    ]
  }
}

# --- ECS Cluster ---
resource "aws_ecs_cluster" "main" {
  name = "${var.project_name}-cluster"

  tags = {
    Name = "${var.project_name}-cluster"
  }
}

# --- CloudWatch Log Groups (retención 7 días para optimizar costos) ---
resource "aws_cloudwatch_log_group" "ecs" {
  for_each = toset(var.microservices)

  name              = "/ecs/${var.project_name}-${var.environment}-${each.key}"
  retention_in_days = 7

  tags = {
    Service = each.key
  }
}

# --- Task Definitions Fargate ---
resource "aws_ecs_task_definition" "services" {
  for_each = toset(var.microservices)

  family                   = "task-${var.project_name}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = tostring(var.ecs_task_cpu)
  memory                   = tostring(var.ecs_task_memory)
  execution_role_arn       = local.effective_execution_role_arn
  task_role_arn            = local.effective_task_role_arn

  container_definitions = jsonencode([
    {
      name      = "${var.project_name}-${each.key}"
      image     = "${aws_ecr_repository.services[each.key].repository_url}:${lookup(var.image_tags, each.key, "latest")}"
      essential = true
      portMappings = [
        {
          containerPort = 8000
          protocol      = "tcp"
        }
      ]
      environment = local.service_envs[each.key]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.ecs[each.key].name
          "awslogs-region"        = var.aws_region
          "awslogs-stream-prefix" = "ecs"
        }
      }
    }
  ])

  tags = {
    Name    = "task-${var.project_name}-${each.key}"
    Service = each.key
  }
}

# --- ECS Services Fargate en Subredes Privadas Multi-AZ ---
resource "aws_ecs_service" "services" {
  for_each = toset(var.microservices)

  name                              = "svc-${var.project_name}-${each.key}"
  cluster                           = aws_ecs_cluster.main.id
  task_definition                   = aws_ecs_task_definition.services[each.key].arn
  desired_count                     = var.ecs_desired_count
  launch_type                       = "FARGATE"
  health_check_grace_period_seconds = 90

  network_configuration {
    subnets          = aws_subnet.app_private[*].id
    security_groups  = [aws_security_group.ecs_tasks.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.services[each.key].arn
    container_name   = "${var.project_name}-${each.key}"
    container_port   = 8000
  }

  # Permite que GitOps (actualización de revisiones) y Application Auto Scaling
  # gestionen task_definition y desired_count sin entrar en conflicto con Terraform
  lifecycle {
    ignore_changes = [desired_count, task_definition]
  }

  depends_on = [aws_lb_listener.http]

  tags = {
    Name    = "svc-${var.project_name}-${each.key}"
    Service = each.key
  }
}

# --- Application Auto Scaling por CPU (min 1, max 3, objetivo 70%) ---
resource "aws_appautoscaling_target" "ecs" {
  for_each = aws_ecs_service.services

  max_capacity       = var.ecs_max_capacity
  min_capacity       = var.ecs_min_capacity
  resource_id        = "service/${aws_ecs_cluster.main.name}/${each.value.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

resource "aws_appautoscaling_policy" "ecs_cpu" {
  for_each = aws_appautoscaling_target.ecs

  name               = "cpu-scaling-${aws_ecs_service.services[each.key].name}"
  policy_type        = "TargetTrackingScaling"
  resource_id        = each.value.resource_id
  scalable_dimension = each.value.scalable_dimension
  service_namespace  = each.value.service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
    target_value       = var.ecs_cpu_target_value
    scale_out_cooldown = 60
    scale_in_cooldown  = 120
  }
}
