# Recreate the ShopNow lab

This recreates billable AWS resources. The database contents and Redis counters are fresh; the sample products are re-seeded. Allow time for AWS to provision the EKS cluster, RDS, Redis, Fargate and load balancers. Confirm the account and estimate costs before applying. The lab uses restricted HTTP and sample data only.

## Prerequisites

Install AWS CLI v2, Terraform, Docker with Compose, jq, envsubst, Helm, Python 3, and a kubectl version compatible with the EKS cluster. The IAM principal needs the required AWS permissions. Configure AWS credentials and verify the account with `aws sts get-caller-identity`. Region: `eu-west-1`.

From this project directory, determine your current public IPv4 address and replace the old value in `terraform/lab.auto.tfvars` with `trusted_cidr = "YOUR_IP/32"`. The same CIDR must be passed to the EKS deployment below. Do not open access to the world. If the address changes, update Terraform and the Ingress.

## 1. Create infrastructure

```sh
terraform -chdir=terraform init
terraform -chdir=terraform validate
terraform -chdir=terraform plan
terraform -chdir=terraform apply
```

The configuration creates the ECS services before images have been pushed and before the sample databases are initialized, so tasks may initially fail or retry. This is expected until the following steps complete. RDS is configured with deletion protection; its master credential is managed by Secrets Manager. Keep the local Terraform state private and preserve it until cleanup.

## 2. Build and push the application images

```sh
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT.dkr.ecr.eu-west-1.amazonaws.com"
aws ecr get-login-password --region eu-west-1 | docker login --username AWS --password-stdin "$REGISTRY"
for component in frontend backend; do
  docker build -t "shopnow-$component:latest" "$component"
  docker tag "shopnow-$component:latest" "$REGISTRY/shopnow-lab/$component:latest"
  docker push "$REGISTRY/shopnow-lab/$component:latest"
done
```

## 3. Initialize and deploy

```sh
scripts/seed-aws.sh
aws ecs update-service --region eu-west-1 --cluster shopnow-lab --service backend --force-new-deployment
aws ecs update-service --region eu-west-1 --cluster shopnow-lab --service frontend --force-new-deployment
export TRUSTED_CIDR="YOUR_IP/32"
scripts/install-eks.sh
```

The seed task creates `shopnow_ecs` and `shopnow_eks`, then inserts the products. The EKS script configures CoreDNS, installs the AWS Load Balancer Controller from the pinned chart, fetches the RDS secret directly into a Kubernetes Secret, and applies the manifests. It needs the Terraform outputs and the trusted CIDR. The secret is not written to a local manifest.

Check ECS with `aws ecs describe-services --region eu-west-1 --cluster shopnow-lab --services frontend backend` and EKS with `kubectl -n shopnow get deployments,pods,ingress` (set `KUBECONFIG=/tmp/shopnow-kubeconfig` if using the script's default). Get the ECS URL with `terraform -chdir=terraform output -raw ecs_url`. Wait for both ALBs and targets to become healthy, then run the recovery walkthrough in `WALKTHROUGH.md`.

## 4. Remove the lab afterward

Use the cleanup instructions in `terraform/README.md`. Delete the EKS Ingress first and wait for its ALB to disappear; remove ECR images; disable RDS deletion protection; then destroy with Terraform. Confirm all billable resources are gone. ECR images, the databases and Redis data are deleted, but this project and its configuration can be used again.
