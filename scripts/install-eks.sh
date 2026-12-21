#!/usr/bin/env bash
set -euo pipefail
# Run from the project root after Terraform, image push, and database seeding.
: "${TF:=terraform}" "${KUBECTL:=kubectl}" "${HELM:=helm}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
output() { "$TF" -chdir="$ROOT/terraform" output -raw "$1"; }
export AWS_REGION=$(output region)
export KUBECONFIG=${KUBECONFIG:-/tmp/shopnow-kubeconfig}
CLUSTER=$(output eks_cluster_name)
VPC=$(output vpc_id)
ROLE=$(output load_balancer_controller_role_arn)
SECRET_ARN=$(output rds_secret_arn)
export RDS_HOST=$(output rds_address)
export REDIS_HOST=$(output redis_address)
ACCOUNT=$(output account_id)
export FRONTEND_IMAGE="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com/shopnow-lab/frontend:latest"
export BACKEND_IMAGE="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com/shopnow-lab/backend:latest"
: "${TRUSTED_CIDR:?Set TRUSTED_CIDR to the same trusted /32 used by Terraform}"
export TRUSTED_CIDR
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER" --kubeconfig "$KUBECONFIG" >/dev/null
"$KUBECTL" -n kube-system patch deployment coredns --type merge -p '{"spec":{"template":{"metadata":{"annotations":{"eks.amazonaws.com/compute-type":null}}}}}'
if ! "$KUBECTL" -n kube-system rollout status deployment/coredns --timeout=10s; then
  "$KUBECTL" -n kube-system rollout restart deployment/coredns
fi
"$KUBECTL" -n kube-system rollout status deployment/coredns --timeout=10m
"$KUBECTL" -n kube-system create serviceaccount aws-load-balancer-controller --dry-run=client -o yaml | "$KUBECTL" apply -f -
"$KUBECTL" -n kube-system annotate serviceaccount aws-load-balancer-controller "eks.amazonaws.com/role-arn=$ROLE" --overwrite
printf '%s  %s\n' '5c123ddd6a9f847963d98d513551a9d31f3645b663caca5b118c132dd7a49e76' "$ROOT/k8s/aws-load-balancer-controller-3.6.3.tgz" | sha256sum -c -
"$HELM" upgrade --install aws-load-balancer-controller "$ROOT/k8s/aws-load-balancer-controller-3.6.3.tgz" -n kube-system --version 3.6.3 --set clusterName="$CLUSTER" --set serviceAccount.create=false --set serviceAccount.name=aws-load-balancer-controller --set region="$AWS_REGION" --set vpcId="$VPC" --wait --timeout 10m
"$KUBECTL" create namespace shopnow --dry-run=client -o yaml | "$KUBECTL" apply -f -
# Pass the secret directly to kubectl over stdin, never as an argument or file.
SECRET_ARN="$SECRET_ARN" KUBECTL="$KUBECTL" python3 - <<'PY'
import base64, json, os, subprocess
raw = subprocess.check_output(['aws','secretsmanager','get-secret-value','--region',os.environ['AWS_REGION'],'--secret-id',os.environ['SECRET_ARN'],'--query','SecretString','--output','text'], text=True)
password = json.loads(raw)['password']
secret = {'apiVersion':'v1','kind':'Secret','metadata':{'name':'shopnow-db','namespace':'shopnow'},'type':'Opaque','data':{'password':base64.b64encode(password.encode()).decode()}}
subprocess.run([os.environ['KUBECTL'],'apply','-f','-'], input=json.dumps(secret), text=True, check=True)
PY
envsubst '${FRONTEND_IMAGE} ${BACKEND_IMAGE} ${RDS_HOST} ${REDIS_HOST} ${TRUSTED_CIDR}' < "$ROOT/k8s/app.yaml.template" | "$KUBECTL" apply -f -
"$KUBECTL" -n shopnow rollout status deployment/backend --timeout=10m
"$KUBECTL" -n shopnow rollout status deployment/frontend --timeout=10m
"$KUBECTL" -n shopnow get ingress frontend
