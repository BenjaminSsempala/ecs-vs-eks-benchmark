#!/usr/bin/env bash
# Spin the whole lab up in one go: infra, images, seed, ECS rollout, EKS install. Run from anywhere.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
export PATH="$HOME/.local/bin:$PATH" KUBECONFIG=${KUBECONFIG:-/tmp/shopnow-kubeconfig}
REGION=eu-west-1
for tool in aws terraform docker jq envsubst helm kubectl gh curl; do command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }; done
aws sts get-caller-identity --query Account --output text >/dev/null

# Lock access to this machine's current public IP (it changes on some networks)
IP=$(curl -s -4 --max-time 10 https://checkip.amazonaws.com)
sed -i "s#^trusted_cidr = \".*\"#trusted_cidr = \"$IP/32\"#" "$ROOT/infra/lab.auto.tfvars"
echo "Trusted IP: $IP/32"

# Infrastructure (about 15 minutes, EKS is the slow part)
terraform -chdir="$ROOT/infra" init -input=false >/dev/null
terraform -chdir="$ROOT/infra" apply -input=false -auto-approve

# Build and push both images
ACCOUNT=$(terraform -chdir="$ROOT/infra" output -raw account_id)
REGISTRY="$ACCOUNT.dkr.ecr.$REGION.amazonaws.com"
aws ecr get-login-password --region "$REGION" | docker login --username AWS --password-stdin "$REGISTRY"
for component in frontend backend; do
  docker build -t "$REGISTRY/shopnow-lab/$component:latest" "$ROOT/app/$component"
  docker push "$REGISTRY/shopnow-lab/$component:latest"
done

# Seed both databases, then restart ECS so tasks pick up the images
"$ROOT/scripts/seed-aws.sh"
for service in backend frontend; do
  aws ecs update-service --region "$REGION" --cluster shopnow-lab --service "$service" --force-new-deployment >/dev/null
done

# If the Helm repo site is unreachable, fetch the same chart from GitHub and check its published digest
if ! curl -s -o /dev/null --max-time 15 https://aws.github.io/eks-charts/index.yaml; then
  TMP=$(mktemp -d)
  gh api 'repos/aws/eks-charts/contents/aws-load-balancer-controller-3.8.0.tgz?ref=gh-pages' -H 'Accept: application/vnd.github.raw' > "$TMP/lbc.tgz"
  # Save the index first: awk exits at the first match, which would SIGPIPE a live pipe under pipefail
  gh api 'repos/aws/eks-charts/contents/index.yaml?ref=gh-pages' -H 'Accept: application/vnd.github.raw' > "$TMP/index.yaml"
  WANT=$(awk '/^  aws-load-balancer-controller:/{f=1} f&&/digest:/{d=$2} f&&/version: 3.8.0$/{print d; exit}' "$TMP/index.yaml")
  [[ -n "$WANT" && "$(sha256sum "$TMP/lbc.tgz" | cut -d' ' -f1)" == "$WANT" ]] || { echo "Chart digest mismatch" >&2; exit 1; }
  export LBC_CHART="$TMP/lbc.tgz"
  echo "Helm repo unreachable; using digest-checked chart from GitHub"
fi
"$ROOT/scripts/install-eks.sh"

# Wait for ECS and print both URLs
aws ecs wait services-stable --region "$REGION" --cluster shopnow-lab --services backend frontend
echo "ECS: $(terraform -chdir="$ROOT/infra" output -raw ecs_url)"
echo "EKS: http://$(kubectl -n shopnow get ingress frontend -o jsonpath='{.status.loadBalancer.ingress[0].hostname}') (ALB may need 1-2 min)"
