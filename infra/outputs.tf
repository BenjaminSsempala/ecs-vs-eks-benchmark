output "account_id" { value = data.aws_caller_identity.current.account_id }
output "region" { value = var.aws_region }
output "vpc_id" { value = aws_vpc.lab.id }
output "public_subnet_ids" { value = aws_subnet.public[*].id }
output "private_subnet_ids" { value = aws_subnet.private[*].id }
output "ecs_cluster_name" { value = aws_ecs_cluster.lab.name }
output "ecs_task_security_group_id" { value = aws_security_group.ecs_tasks.id }
output "eks_cluster_name" { value = aws_eks_cluster.lab.name }
output "eks_cluster_security_group_id" { value = aws_eks_cluster.lab.vpc_config[0].cluster_security_group_id }
output "ecr_repositories" { value = { for k, repo in aws_ecr_repository.app : k => repo.repository_url } }
output "rds_address" { value = aws_db_instance.postgres.address }
output "rds_secret_arn" { value = aws_db_instance.postgres.master_user_secret[0].secret_arn }
output "redis_address" { value = aws_elasticache_replication_group.redis.primary_endpoint_address }
