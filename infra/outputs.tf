output "account_id" { value = data.aws_caller_identity.current.account_id }
output "region" { value = var.aws_region }
output "vpc_id" { value = module.vpc.vpc_id }
output "public_subnet_ids" { value = module.vpc.public_subnets }
output "private_subnet_ids" { value = module.vpc.private_subnets }
output "ecs_cluster_name" { value = module.ecs_cluster.name }
output "ecs_task_security_group_id" { value = aws_security_group.ecs_tasks.id }
output "eks_cluster_name" { value = module.eks.cluster_name }
output "eks_cluster_security_group_id" { value = module.eks.cluster_primary_security_group_id }
output "ecr_repositories" { value = { for k, repo in aws_ecr_repository.app : k => repo.repository_url } }
output "rds_address" { value = aws_db_instance.postgres.address }
output "rds_secret_arn" { value = aws_db_instance.postgres.master_user_secret[0].secret_arn }
output "redis_address" { value = aws_elasticache_replication_group.redis.primary_endpoint_address }
output "load_balancer_controller_role_arn" { value = module.lb_controller_irsa.arn }
output "ecs_url" { value = "http://${module.ecs_alb.dns_name}" }
output "trusted_cidr" { value = var.trusted_cidr }
