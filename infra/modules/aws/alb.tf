# =============================================================================
# Application Load Balancer (ALB) + 5 Target Groups (IP) + Path-Based Routing
# =============================================================================

resource "aws_lb" "api" {
  name               = "alb-${var.project_name}-api"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb_api.id]
  subnets            = aws_subnet.public[*].id

  tags = {
    Name = "alb-${var.project_name}-api"
  }
}

resource "aws_lb_target_group" "services" {
  for_each = toset(var.microservices)

  name        = "tg-ecs-${each.key}"
  port        = 8000
  protocol    = "HTTP"
  vpc_id      = aws_vpc.main.id
  target_type = "ip"

  health_check {
    enabled             = true
    protocol            = "HTTP"
    path                = each.key == "matchmaking" ? "/health" : "/"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
    matcher             = "200"
  }

  tags = {
    Name    = "tg-ecs-${each.key}"
    Service = each.key
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.api.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.services["dashboard"].arn
  }
}

# Reglas de enrutamiento exactas por microservicio (Path-Based Routing)
locals {
  alb_routing_rules = {
    auth_public            = { priority = 10, service = "auth", patterns = ["/api/auth*"] }
    auth_users             = { priority = 11, service = "auth", patterns = ["/api/internal/users*"] }
    auth_notifications     = { priority = 12, service = "auth", patterns = ["/api/internal/notifications*"] }
    auth_conversations     = { priority = 13, service = "auth", patterns = ["/api/internal/conversations*"] }
    graduates_public       = { priority = 20, service = "graduates", patterns = ["/api/modulo1*"] }
    graduates_internal     = { priority = 21, service = "graduates", patterns = ["/api/internal/graduates*"] }
    graduates_matchmaking  = { priority = 22, service = "graduates", patterns = ["/api/internal/matchmaking/graduates*"] }
    companies_public       = { priority = 30, service = "companies", patterns = ["/api/modulo2*"] }
    companies_internal     = { priority = 31, service = "companies", patterns = ["/api/internal/companies*"] }
    companies_jobs         = { priority = 32, service = "companies", patterns = ["/api/internal/jobs*"] }
    companies_applications = { priority = 33, service = "companies", patterns = ["/api/internal/applications*"] }
    companies_programs     = { priority = 34, service = "companies", patterns = ["/api/internal/programs*"] }
    companies_matchmaking  = { priority = 35, service = "companies", patterns = ["/api/internal/matchmaking/jobs*"] }
    matchmaking_api        = { priority = 40, service = "matchmaking", patterns = ["/api/matching*"] }
    matchmaking_direct     = { priority = 41, service = "matchmaking", patterns = ["/matching*"] }
    matchmaking_health     = { priority = 42, service = "matchmaking", patterns = ["/health*"] }
    dashboard_catchall_api = { priority = 50, service = "dashboard", patterns = ["/api*"] }
  }
}

resource "aws_lb_listener_rule" "routes" {
  for_each = local.alb_routing_rules

  listener_arn = aws_lb_listener.http.arn
  priority     = each.value.priority

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.services[each.value.service].arn
  }

  condition {
    path_pattern {
      values = each.value.patterns
    }
  }
}
