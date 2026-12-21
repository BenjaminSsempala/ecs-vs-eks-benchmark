#!/usr/bin/env bash
set -euo pipefail
: "${TF:=terraform}"
ROOT=$(cd "$(dirname "$0")/.." && pwd)
output() { "$TF" -chdir="$ROOT/terraform" output -raw "$1"; }
REGION=$(output region)
CLUSTER=$(output ecs_cluster_name)
SG=$(output ecs_task_security_group_id)
SUBNETS=$("$TF" -chdir="$ROOT/terraform" output -json private_subnet_ids)
NETWORK=$(jq -nc --argjson subnets "$SUBNETS" --arg sg "$SG" '{awsvpcConfiguration:{subnets:$subnets,securityGroups:[$sg],assignPublicIp:"DISABLED"}}')
OVERRIDES='{"containerOverrides":[{"name":"backend","command":["node","seed.js"]}]}'
RESULT=$(aws ecs run-task --region "$REGION" --cluster "$CLUSTER" --launch-type FARGATE --task-definition shopnow-lab-backend --network-configuration "$NETWORK" --overrides "$OVERRIDES" --output json)
TASK=$(jq -r '.tasks[0].taskArn // empty' <<< "$RESULT")
if [[ -z "$TASK" ]]; then echo "Could not start seed task:" >&2; jq '.failures' <<< "$RESULT" >&2; exit 1; fi
echo "Seed task started: $TASK"
aws ecs wait tasks-stopped --region "$REGION" --cluster "$CLUSTER" --tasks "$TASK"
DETAIL=$(aws ecs describe-tasks --region "$REGION" --cluster "$CLUSTER" --tasks "$TASK" --output json)
EXIT_CODE=$(jq -r '.tasks[0].containers[0].exitCode // "missing"' <<< "$DETAIL")
if [[ "$EXIT_CODE" != 0 ]]; then
  jq '{stoppedReason: .tasks[0].stoppedReason, containers: .tasks[0].containers}' <<< "$DETAIL" >&2
  echo "Check /ecs/shopnow-lab/backend in CloudWatch Logs." >&2
  exit 1
fi
echo 'Both benchmark databases have been initialized.'
