# ShopNow comparison walkthrough

Status: preparation in progress; record actual observations below only after running the tests.

## Describe the architecture

Both services use the same frontend and backend images with two replicas each. ECS discovers the backend through Cloud Map; EKS uses a Kubernetes Service. ECS and EKS each use a public ALB restricted to the trusted IP, with lab-only HTTP. Both use one private RDS instance, separate databases and one private Redis instance with separate keys. The services are intentionally single-node, and the VPC uses one NAT gateway.

## Prove the application works

Open each platform's ALB address from the trusted connection. Refresh the catalogue and confirm the three products and increasing counter. Run `curl -f <URL>/api/products` repeatedly for each platform. Capture output, resource counts, image versions and the UTC time.

## Recovery test

1. Confirm each backend has two healthy replicas and the frontend is serving the catalogue.
2. Start `python3 scripts/measure.py <ECS_URL> --output ecs-recovery.csv`. Record UTC time before and after stopping one backend task: `aws ecs list-tasks --cluster shopnow-lab --service-name backend --region eu-west-1`, then `aws ecs stop-task --cluster shopnow-lab --task <TASK_ARN> --reason 'lab recovery test' --region eu-west-1`.
3. Observe replacement with `aws ecs describe-services --cluster shopnow-lab --services backend --region eu-west-1`; record when the replacement is running and healthy, and failures in the CSV.
4. Repeat for EKS using `python3 scripts/measure.py <EKS_URL> --output eks-recovery.csv`, `kubectl -n shopnow get pods -l app=backend -o wide`, and `kubectl -n shopnow delete pod <POD_NAME>`. Observe with `kubectl -n shopnow get pods -l app=backend -w` and record when two pods are ready.
5. Repeat the same workload and number of trials on both. Compare failures, latency and recovery time, not only the moment a replacement starts. Each CSV may contain interruptions unrelated to the tested task. This is not an Availability Zone or database failover test.

## Record results

| Metric | ECS | EKS |
| --- | --- | --- |
| Setup and deployment time | Not measured | Not measured |
| Failure time and replacement-ready time | Not measured | Not measured |
| Successful / failed requests | Not measured | Not measured |
| Cost for test period | Not measured | Not measured |
| Operational notes | Not recorded | Not recorded |

Include EKS system pods, EKS control-plane charges, ALBs, NAT, network usage, RDS, Redis and storage in cost reporting. Shared data and network costs should be identified and allocated consistently. EKS adds per-pod system overhead and rounds Fargate sizes; compare actual provisioned capacity as well as application requests. AWS billing data can arrive later.

## Cleanup

Follow `terraform/README.md`, including deleting EKS ingress before destroying the Terraform resources and deliberately disabling RDS deletion protection. Check the AWS console for leftover billable resources. Local sample volumes can be deleted separately with `docker compose down -v`.
