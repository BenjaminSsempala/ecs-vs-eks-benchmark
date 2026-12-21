#!/usr/bin/env bash
set -euo pipefail
# Run from the project root after Terraform, image push, and database seeding.
: "${TF:=terraform}" "${KUBECTL:=kubectl}" "${HELM:=helm}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
output() { "$TF" -chdir="$ROOT/infra" output -raw "$1"; }
AWS_REGION=$(output region)
export KUBECONFIG=${KUBECONFIG:-/tmp/shopnow-kubeconfig}
CLUSTER=$(output eks_cluster_name)
VPC=$(output vpc_id)
ROLE=$(output load_balancer_controller_role_arn)
SECRET_ARN=$(output rds_secret_arn)
RDS_HOST=$(output rds_address)
REDIS_HOST=$(output redis_address)
ACCOUNT=$(output account_id)
export FRONTEND_IMAGE="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com/shopnow-lab/frontend:latest"
export BACKEND_IMAGE="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com/shopnow-lab/backend:latest"
TRUSTED_CIDR=$(output trusted_cidr)
export AWS_REGION RDS_HOST REDIS_HOST TRUSTED_CIDR

# Point kubectl at the cluster
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER" --kubeconfig "$KUBECONFIG" >/dev/null

# Install the Load Balancer Controller; Helm creates its service account with the IRSA role
# LBC_CHART may point at a local, digest-checked chart file when the Helm repo is unreachable
CHART=${LBC_CHART:-eks/aws-load-balancer-controller}
[[ -z "${LBC_CHART:-}" ]] && "$HELM" repo add eks https://aws.github.io/eks-charts --force-update
"$HELM" upgrade --install aws-load-balancer-controller "$CHART" -n kube-system --version 3.8.0 \
  --set clusterName="$CLUSTER" --set region="$AWS_REGION" --set vpcId="$VPC" \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=$ROLE" \
  --wait --timeout 10m

# Copy the RDS password into a Kubernetes Secret through pipes only, never a file or argument
"$KUBECTL" create namespace shopnow --dry-run=client -o yaml | "$KUBECTL" apply -f -
aws secretsmanager get-secret-value --region "$AWS_REGION" --secret-id "$SECRET_ARN" --query SecretString --output text \
  | jq -j .password \
  | "$KUBECTL" -n shopnow create secret generic shopnow-db --from-file=password=/dev/stdin --dry-run=client -o yaml \
  | "$KUBECTL" apply -f -

# Fill the placeholders in each numbered manifest, apply them in order, then wait for the app
# shellcheck disable=SC2016 # envsubst needs the literal ${VAR} names
for manifest in "$ROOT"/k8s/[0-9]*.yaml; do
  envsubst '${FRONTEND_IMAGE} ${BACKEND_IMAGE} ${RDS_HOST} ${REDIS_HOST} ${TRUSTED_CIDR}' < "$manifest" | "$KUBECTL" apply -f -
done
"$KUBECTL" -n shopnow rollout status deployment/backend --timeout=10m
"$KUBECTL" -n shopnow rollout status deployment/frontend --timeout=10m
"$KUBECTL" -n shopnow get ingress frontend
