# ECS cluster with Container Insights metrics
resource "aws_ecs_cluster" "lab" {
  name = var.name
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}
# Lab-only HTTP. Access is restricted to the trusted operator IP.
resource "aws_security_group" "ecs_alb" {
  name        = "${var.name}-ecs-alb"
  description = "Lab HTTP from trusted operator"
  vpc_id      = module.vpc.vpc_id
}
resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.ecs_alb.id
  description       = "HTTP from the trusted operator IP"
  cidr_ipv4         = var.trusted_cidr
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}
resource "aws_vpc_security_group_egress_rule" "alb_all" {
  security_group_id = aws_security_group.ecs_alb.id
  description       = "All outbound, to tasks and their health checks"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}
# ECS tasks: inbound only from the ALB and from other tasks
resource "aws_security_group" "ecs_tasks" {
  name        = "${var.name}-ecs-tasks"
  description = "ECS tasks for ShopNow"
  vpc_id      = module.vpc.vpc_id
}
resource "aws_vpc_security_group_egress_rule" "tasks_all" {
  security_group_id = aws_security_group.ecs_tasks.id
  description       = "All outbound: ECR, logs, Secrets Manager, data tier"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}
resource "aws_vpc_security_group_ingress_rule" "frontend" {
  security_group_id            = aws_security_group.ecs_tasks.id
  description                  = "Frontend from the ECS ALB"
  referenced_security_group_id = aws_security_group.ecs_alb.id
  from_port                    = 8080
  to_port                      = 8080
  ip_protocol                  = "tcp"
}
resource "aws_vpc_security_group_ingress_rule" "backend" {
  security_group_id            = aws_security_group.ecs_tasks.id
  description                  = "Backend from other ECS tasks"
  referenced_security_group_id = aws_security_group.ecs_tasks.id
  from_port                    = 3000
  to_port                      = 3000
  ip_protocol                  = "tcp"
}
resource "aws_lb" "ecs" {
  name               = "${var.name}-ecs"
  load_balancer_type = "application"
  security_groups    = [aws_security_group.ecs_alb.id]
  subnets            = module.vpc.public_subnets
}
resource "aws_lb_target_group" "frontend" {
  name        = "${var.name}-frontend"
  port        = 8080
  protocol    = "HTTP"
  vpc_id      = module.vpc.vpc_id
  target_type = "ip"
  health_check { path = "/health" }
}
resource "aws_lb_listener" "ecs" {
  load_balancer_arn = aws_lb.ecs.arn
  port              = 80
  protocol          = "HTTP"
  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.frontend.arn
  }
}
resource "aws_service_discovery_private_dns_namespace" "ecs" {
  name = "shopnow.internal"
  vpc  = module.vpc.vpc_id
}
resource "aws_service_discovery_service" "backend" {
  name = "backend"
  dns_config {
    namespace_id   = aws_service_discovery_private_dns_namespace.ecs.id
    routing_policy = "MULTIVALUE"
    dns_records {
      ttl  = 10
      type = "A"
    }
  }
  health_check_custom_config {}
}
resource "aws_cloudwatch_log_group" "ecs" {
  for_each          = toset(["frontend", "backend"])
  name              = "/ecs/${var.name}/${each.key}"
  retention_in_days = 7
}
resource "aws_iam_role" "ecs_execution" {
  name               = "${var.name}-ecs-execution"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Principal = { Service = "ecs-tasks.amazonaws.com" }, Action = "sts:AssumeRole" }] })
}
resource "aws_iam_role_policy_attachment" "ecs_execution" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}
resource "aws_iam_role_policy" "ecs_secret" {
  role   = aws_iam_role.ecs_execution.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = aws_db_instance.postgres.master_user_secret[0].secret_arn }] })
}
locals {
  ecs_app = {
    frontend = {
      port        = 8080
      environment = [{ name = "BACKEND_URL", value = "http://backend.shopnow.internal:3000" }]
      secrets     = []
    }
    backend = {
      port = 3000
      environment = [
        { name = "PGHOST", value = aws_db_instance.postgres.address },
        { name = "PGUSER", value = "shopnowadmin" },
        { name = "PGDATABASE", value = "shopnow_ecs" },
        { name = "PGSSLMODE", value = "require" },
        { name = "REDIS_URL", value = "rediss://${aws_elasticache_replication_group.redis.primary_endpoint_address}:6379" },
        { name = "REDIS_COUNTER_KEY", value = "shopnow:ecs:catalogue:views" }
      ]
      secrets = [{ name = "PGPASSWORD", valueFrom = "${aws_db_instance.postgres.master_user_secret[0].secret_arn}:password::" }]
    }
  }
}
resource "aws_ecs_task_definition" "app" {
  for_each                 = local.ecs_app
  family                   = "${var.name}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  container_definitions = jsonencode([{
    name         = each.key, image = "${aws_ecr_repository.app[each.key].repository_url}:latest", essential = true
    portMappings = [{ containerPort = each.value.port, protocol = "tcp" }]
    environment  = each.value.environment
    secrets      = each.value.secrets
    healthCheck = {
      command  = ["CMD-SHELL", "node -e \"require('http').get('http://127.0.0.1:${each.value.port}/health', r => process.exit(r.statusCode === 200 ? 0 : 1)).on('error', () => process.exit(1))\""]
      interval = 15, timeout = 5, retries = 3, startPeriod = 30
    }
    logConfiguration = { logDriver = "awslogs", options = { awslogs-group = aws_cloudwatch_log_group.ecs[each.key].name, awslogs-region = var.aws_region, awslogs-stream-prefix = "app" } }
  }])
}
resource "aws_ecs_service" "backend" {
  name            = "backend"
  cluster         = aws_ecs_cluster.lab.id
  task_definition = aws_ecs_task_definition.app["backend"].arn
  desired_count   = 2
  launch_type     = "FARGATE"
  network_configuration {
    subnets         = module.vpc.private_subnets
    security_groups = [aws_security_group.ecs_tasks.id]
  }
  service_registries { registry_arn = aws_service_discovery_service.backend.arn }
  depends_on = [aws_iam_role_policy.ecs_secret, aws_iam_role_policy_attachment.ecs_execution]
}
resource "aws_ecs_service" "frontend" {
  name            = "frontend"
  cluster         = aws_ecs_cluster.lab.id
  task_definition = aws_ecs_task_definition.app["frontend"].arn
  desired_count   = 2
  launch_type     = "FARGATE"
  network_configuration {
    subnets         = module.vpc.private_subnets
    security_groups = [aws_security_group.ecs_tasks.id]
  }
  load_balancer {
    target_group_arn = aws_lb_target_group.frontend.arn
    container_name   = "frontend"
    container_port   = 8080
  }
  depends_on = [aws_lb_listener.ecs, aws_iam_role_policy_attachment.ecs_execution]
}
output "ecs_url" { value = "http://${aws_lb.ecs.dns_name}" }
