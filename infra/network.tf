locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 2)
}

# VPC across 2 AZs: public subnets for ALBs and NAT, private subnets for compute and data
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.9.0"

  name            = var.name
  cidr            = "10.42.0.0/16"
  azs             = local.azs
  public_subnets  = ["10.42.0.0/24", "10.42.1.0/24"]
  private_subnets = ["10.42.10.0/24", "10.42.11.0/24"]

  # One NAT gateway keeps lab costs down but is a single-AZ dependency
  enable_nat_gateway = true
  single_nat_gateway = true

  # Tags the AWS Load Balancer Controller uses to pick ALB subnets
  public_subnet_tags  = { "kubernetes.io/role/elb" = "1" }
  private_subnet_tags = { "kubernetes.io/role/internal-elb" = "1" }
}

# Image layer pulls from ECR go to S3 directly instead of through the NAT
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = module.vpc.vpc_id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = module.vpc.private_route_table_ids
}
