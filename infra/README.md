# AWS foundation (lab)

This configuration provisions the agreed Ireland-region lab foundation: a VPC in two Availability Zones, one NAT gateway, ECS and EKS Fargate clusters, ECR image repositories, single-node encrypted Valkey and a private single-instance PostgreSQL database. The single NAT and data instances are availability limits. It also declares ECS services and a restricted HTTP load balancer. The images and separate ECS/EKS databases must be prepared before those services can become healthy. The EKS ingress controller, EKS deployment, and database seed data require additional setup.

## Before applying

- Verify the AWS account and region with `aws sts get-caller-identity` and `aws configure get region`.
- Install Terraform and the AWS CLI. Use credentials with permission to create these resources and IAM roles.
- Set `trusted_cidr` to the operator's current public IPv4 address with `/32` in an untracked `lab.auto.tfvars`. Only this address can reach the public EKS API; later storefront rules must use the same CIDR. Update it when the address changes.
- Review `terraform plan` and the estimated running costs. EKS, NAT, RDS, Valkey, Fargate and load balancers can incur charges while idle; a single NAT gateway also bills for data processed.

Run `terraform init`, `terraform validate`, `terraform plan`, and `terraform apply`. The state is local and can contain sensitive infrastructure details; never commit or share it. RDS generates and stores its master credential in Secrets Manager. Preserve state through cleanup.

Fargate profiles match `kube-system` and `shopnow`. CoreDNS is an EKS managed add-on configured for Fargate. The AWS Load Balancer Controller and the application are installed by `scripts/install-eks.sh`, not here.

## Cleanup

Delete the Kubernetes Ingress and any Kubernetes-created load balancers first. Tear down any separate ECS services and load balancers. Then change `deletion_protection` to false in `data.tf`, apply that change, and run `terraform destroy`. The RDS final snapshot is disabled deliberately for this disposable sample-data lab. Verify in the AWS console that load balancers, NAT gateways, EKS clusters and data services are gone. Destroying the database permanently deletes its contents.

## Lab security exception

The ECS load balancer uses HTTP rather than HTTPS, as requested for this short-lived sample-data lab, and allows ingress only from the configured trusted IPv4 address. The standard Terraform policy checker reports the missing HTTPS listener and HTTP redirect as failures; this is a deliberate lab exception, not a production configuration. The Kubernetes ingress uses the same restriction.

ECR repositories contain pushed images and Terraform will not delete a nonempty repository. Before `terraform destroy`, delete the lab images (this affects only the named lab repositories). Some images can be referenced by manifest lists, so repeat the command until both repositories return empty lists:

```bash
for repo in shopnow-lab/frontend shopnow-lab/backend; do
  ids=$(aws ecr list-images --region eu-west-1 --repository-name "$repo" --query imageIds --output json)
  if [ "$(printf '%s' "$ids" | jq length)" -gt 0 ]; then
    aws ecr batch-delete-image --region eu-west-1 --repository-name "$repo" --image-ids "$ids"
  fi
done
```

If Terraform reports the security group for an EKS-created load balancer is still in use, wait for the Ingress-created load balancer to disappear before retrying destroy. Kubernetes Secrets contain the RDS lab credential; remove the namespace as part of cluster cleanup and do not export Secrets to files.
