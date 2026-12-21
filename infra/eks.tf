# EKS control plane with Fargate profiles for system and app pods
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.30.2"

  name               = var.name
  kubernetes_version = "1.37"
  vpc_id             = module.vpc.vpc_id
  subnet_ids         = module.vpc.private_subnets

  # Public API endpoint, reachable only from the operator's IP
  endpoint_public_access       = true
  endpoint_public_access_cidrs = [var.trusted_cidr]

  # Lets the identity that runs Terraform use kubectl
  enable_cluster_creator_admin_permissions = true

  # No EC2 worker nodes on Fargate, so no node security group
  create_node_security_group = false

  fargate_profiles = {
    system  = { selectors = [{ namespace = "kube-system" }] }
    shopnow = { selectors = [{ namespace = "shopnow" }] }
  }

  # CoreDNS as an EKS managed add-on, configured to run on Fargate
  addons = {
    coredns = {
      addon_version               = "v1.14.7-eksbuild.42"
      most_recent                 = false
      resolve_conflicts_on_create = "OVERWRITE"
      configuration_values        = jsonencode({ computeType = "Fargate" })
    }
  }
}

# IAM role the Load Balancer Controller's service account assumes (IRSA)
module "lb_controller_irsa" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts"
  version = "6.12.0"

  name                                   = "${var.name}-lb-controller"
  attach_load_balancer_controller_policy = true
  oidc_providers = {
    main = {
      provider_arn               = module.eks.oidc_provider_arn
      namespace_service_accounts = ["kube-system:aws-load-balancer-controller"]
    }
  }
}
