# Settings both services share; sized to match the EKS pods
locals {
  ecs_service_defaults = {
    cpu                        = 256
    memory                     = 512
    desired_count              = 2
    enable_autoscaling         = false
    create_tasks_iam_role      = false
    create_security_group      = false
    deployment_circuit_breaker = { enable = true, rollback = true }
  }
  ecs_health_check = {
    interval    = 15
    timeout     = 5
    retries     = 3
    startPeriod = 30
  }
}

# ECS cluster with Container Insights metrics
module "ecs_cluster" {
  source  = "terraform-aws-modules/ecs/aws//modules/cluster"
  version = "7.9.0"

  name = var.name

  # ECS Exec is not used, so no exec log group
  create_cloudwatch_log_group = false
}

# Public ALB for the ECS frontend. Lab-only HTTP, restricted to the trusted operator IP.
module "ecs_alb" {
  source  = "terraform-aws-modules/alb/aws"
  version = "10.5.1"

  name                       = "${var.name}-ecs"
  vpc_id                     = module.vpc.vpc_id
  subnets                    = module.vpc.public_subnets
  enable_deletion_protection = false

  security_group_ingress_rules = {
    http = {
      description = "HTTP from the trusted operator IP"
      from_port   = 80
      to_port     = 80
      ip_protocol = "tcp"
      cidr_ipv4   = var.trusted_cidr
    }
  }
  security_group_egress_rules = {
    vpc = {
      description = "To tasks and their health checks inside the VPC"
      ip_protocol = "-1"
      cidr_ipv4   = module.vpc.vpc_cidr_block
    }
  }

  listeners = {
    http = {
      port     = 80
      protocol = "HTTP"
      forward  = { target_group_key = "frontend" }
    }
  }

  # ECS registers task IPs itself, so the module creates no attachments
  target_groups = {
    frontend = {
      name              = "${var.name}-frontend"
      protocol          = "HTTP"
      port              = 8080
      target_type       = "ip"
      create_attachment = false
      health_check      = { path = "/health" }
    }
  }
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
  referenced_security_group_id = module.ecs_alb.security_group_id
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

# Cloud Map: backend.shopnow.internal resolves to the healthy backend task IPs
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

# Backend service: 2 tasks, registered in Cloud Map, password injected from Secrets Manager
module "ecs_backend" {
  source  = "terraform-aws-modules/ecs/aws//modules/service"
  version = "7.9.0"

  name                       = "backend"
  family                     = "${var.name}-backend"
  cluster_arn                = module.ecs_cluster.arn
  cpu                        = local.ecs_service_defaults.cpu
  memory                     = local.ecs_service_defaults.memory
  desired_count              = local.ecs_service_defaults.desired_count
  enable_autoscaling         = local.ecs_service_defaults.enable_autoscaling
  create_tasks_iam_role      = local.ecs_service_defaults.create_tasks_iam_role
  create_security_group      = local.ecs_service_defaults.create_security_group
  deployment_circuit_breaker = local.ecs_service_defaults.deployment_circuit_breaker
  subnet_ids                 = module.vpc.private_subnets
  security_group_ids         = [aws_security_group.ecs_tasks.id]

  # Execution role may read only the RDS password secret
  task_exec_secret_arns = [aws_db_instance.postgres.master_user_secret[0].secret_arn]

  service_registries = { registry_arn = aws_service_discovery_service.backend.arn }

  container_definitions = {
    backend = {
      image        = "${aws_ecr_repository.app["backend"].repository_url}:latest"
      portMappings = [{ name = "backend", containerPort = 3000, protocol = "tcp" }]
      environment = [
        { name = "PGHOST", value = aws_db_instance.postgres.address },
        { name = "PGUSER", value = "shopnowadmin" },
        { name = "PGDATABASE", value = "shopnow_ecs" },
        { name = "PGSSLMODE", value = "require" },
        { name = "REDIS_URL", value = "rediss://${aws_elasticache_replication_group.redis.primary_endpoint_address}:6379" },
        { name = "REDIS_COUNTER_KEY", value = "shopnow:ecs:catalogue:views" }
      ]
      secrets = [{ name = "PGPASSWORD", valueFrom = "${aws_db_instance.postgres.master_user_secret[0].secret_arn}:password::" }]
      healthCheck = merge(local.ecs_health_check, {
        command = ["CMD-SHELL", "node -e \"require('http').get('http://127.0.0.1:3000/health', r => process.exit(r.statusCode === 200 ? 0 : 1)).on('error', () => process.exit(1))\""]
      })
      cloudwatch_log_group_retention_in_days = 7
    }
  }
}

# Frontend service: 2 tasks behind the ALB, finds the backend through Cloud Map
module "ecs_frontend" {
  source  = "terraform-aws-modules/ecs/aws//modules/service"
  version = "7.9.0"

  name                       = "frontend"
  family                     = "${var.name}-frontend"
  cluster_arn                = module.ecs_cluster.arn
  cpu                        = local.ecs_service_defaults.cpu
  memory                     = local.ecs_service_defaults.memory
  desired_count              = local.ecs_service_defaults.desired_count
  enable_autoscaling         = local.ecs_service_defaults.enable_autoscaling
  create_tasks_iam_role      = local.ecs_service_defaults.create_tasks_iam_role
  create_security_group      = local.ecs_service_defaults.create_security_group
  deployment_circuit_breaker = local.ecs_service_defaults.deployment_circuit_breaker
  subnet_ids                 = module.vpc.private_subnets
  security_group_ids         = [aws_security_group.ecs_tasks.id]

  load_balancer = {
    service = {
      target_group_arn = module.ecs_alb.target_groups["frontend"].arn
      container_name   = "frontend"
      container_port   = 8080
    }
  }

  container_definitions = {
    frontend = {
      image        = "${aws_ecr_repository.app["frontend"].repository_url}:latest"
      portMappings = [{ name = "frontend", containerPort = 8080, protocol = "tcp" }]
      environment  = [{ name = "BACKEND_URL", value = "http://backend.shopnow.internal:3000" }]
      healthCheck = merge(local.ecs_health_check, {
        command = ["CMD-SHELL", "node -e \"require('http').get('http://127.0.0.1:8080/health', r => process.exit(r.statusCode === 200 ? 0 : 1)).on('error', () => process.exit(1))\""]
      })
      cloudwatch_log_group_retention_in_days = 7
    }
  }
}
