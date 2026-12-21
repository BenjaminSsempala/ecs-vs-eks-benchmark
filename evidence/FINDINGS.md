# ECS vs EKS on AWS: findings and evidence

Run on 2026-12-21 in eu-west-1 from commit `3835120` (plus the Cloud Map fix below). The same frontend and backend images ran on both platforms, with two replicas each at 0.25 vCPU / 512 MiB, in front of shared RDS PostgreSQL 18 and ElastiCache Valkey 9.2.

## Summary

| Metric | ECS Fargate | EKS Fargate |
| --- | --- | --- |
| App works (products + counter) | Yes | Yes |
| Platform setup time | about 2.5 min (cluster 13 s, ALB 2m19s, services 2m27s) | about 16 min (cluster 8m51s, Fargate profiles 3m17s, CoreDNS 1m9s, then `install-eks.sh` 3m) |
| Recovery after killing 1 of 2 backends | 57.9 s, 62.3 s (mean 60.1 s) | 57.5 s, 48.6 s (mean 53.1 s) |
| Failed requests during the kill | 0 of 531 | 0 of 554 |
| Latency p50 / p95 during trials | 518–558 ms / 641–762 ms | 510–523 ms / 625–640 ms |
| Fargate size per app replica | 0.25 vCPU / 0.5 GB | 0.25 vCPU / **1 GB** |
| Extra platform pods | none | 4 (2 Load Balancer Controller, 2 CoreDNS) |
| Platform-specific cost | **≈ $0.075/h (~$54/month)** | **≈ $0.233/h (~$170/month)** |

Shared by both: NAT gateway, RDS and Valkey ≈ $0.079/h (~$57/month). Infrastructure for both was created by one `terraform apply`: 84 resources in 14 min 29 s.

## 1. Both platforms serve the app

- ECS: ALB → frontend tasks → `backend.shopnow.internal` (Cloud Map) → backend tasks → RDS + Valkey over TLS. See [ecs-state.txt](ecs-state.txt).
- EKS: ALB created by the Load Balancer Controller from the Ingress → frontend pods (target type `ip`) → `backend.shopnow.svc.cluster.local` (ClusterIP) → backend pods. See [eks-state.txt](eks-state.txt).
- Each platform increments its own counter key, so their view counts are independent.

## 2. Recovery test

Method: [`scripts/measure.py`](../scripts/measure.py) requested `/api/products` every 0.5 s for 150 s. About 20 s in, one backend was killed: `aws ecs stop-task` on ECS, `kubectl delete pod` on EKS. A second loop logged the replacement until the platform was back to two healthy backends that discovery listed and the killed one was gone.

| Trial | Requests | Failed | p50 | p95 | Max | Recovered after |
| --- | --- | --- | --- | --- | --- | --- |
| [ECS 1](ecs-trial1-timeline.txt) | 277 | 0 | 518 ms | 641 ms | 818 ms | 57.9 s |
| [ECS 2](ecs-trial2-timeline.txt) | 254 | 0 | 558 ms | 762 ms | 1433 ms | 62.3 s |
| [EKS 1](eks-trial1-timeline.txt) | 281 | 0 | 510 ms | 625 ms | 1508 ms | 57.5 s |
| [EKS 2](eks-trial2-timeline.txt) | 273 | 0 | 523 ms | 640 ms | 1547 ms | 48.6 s |
| [EKS, interrupted](eks-trial1-interrupted-timeline.txt) | 142 | 0 | 515 ms | 661 ms | 1135 ms | 47.2 s |

The interrupted run lost its request log after 77 s when the operator session ended. It is kept for completeness but not counted in the summary.

What the timelines show:
- **No request failed on either platform.** The surviving replica served everything while the replacement started.
- **Recovery time is set mostly by Fargate, which both platforms share.** From the kill to the new container running took 36–47 s on ECS and 43–49 s on EKS. Most of that is Fargate starting a new VM.
- **The two platforms spend that time differently.** EKS created the replacement pod within about 6 s, then waited about 37 s for Fargate. ECS only showed the replacement task 14–23 s after the kill, then took 22–24 s to get it running.
- **Treat the difference with care.** It's two trials each, and the ECS loop sampled every ~7 s (the AWS CLI is slower) against ~1 s for kubectl. ECS times are therefore up to ~7 s late. Read the results as "both about a minute", not "EKS is faster".
- Latency is dominated by the ~500 ms round trip from the operator's location to Ireland, not by the app. It barely moved during recovery.

## 3. Cost (eu-west-1 on-demand, AWS Pricing API)

Unit prices: Fargate $0.04048 per vCPU-hour and $0.004445 per GB-hour; EKS control plane $0.10/h; ALB $0.0252/h; NAT $0.048/h; RDS db.t4g.micro $0.017/h; ElastiCache cache.t4g.micro Valkey $0.0136/h.

| Per hour | ECS | EKS |
| --- | --- | --- |
| 4 app replicas | 4 × (0.25 vCPU + 0.5 GB) = $0.049 | 4 × (0.25 vCPU + **1 GB**) = $0.058 |
| Platform pods | none | 4 × (0.25 vCPU + 0.5 GB) = $0.049 |
| Control plane | free | $0.100 |
| ALB (hourly part) | $0.025 | $0.025 |
| **Total** | **$0.075** | **$0.233** |

Fargate sizes come from each pod's `CapacityProvisioned` annotation ([eks-fargate-sizes.txt](eks-fargate-sizes.txt)). This excludes ALB capacity units (LCUs), data transfer and log storage, which are small at lab traffic. Most of the EKS premium is fixed (control plane plus system pods), so its share shrinks as the app grows.

## 4. Other findings

1. **EKS pods get more memory than they ask for, and you pay for it.** A pod requesting 512 MiB ran on a 1 GB Fargate VM, because Fargate adds 256 MB for the Kubernetes agents and rounds up. The same container on ECS ran in 0.5 GB.
2. **EKS didn't spread the frontend across AZs.** Both frontend pods ran in eu-west-1b, while ECS spread its tasks across 1a and 1b by default. Kubernetes needs `topologySpreadConstraints` to do this.
3. **Cloud Map isn't told about container health.** The ECS timelines show the new task registered in Cloud Map while it was still ACTIVATING, about 22 s before its health check passed. No requests failed because the backend starts quickly, but a slow-starting service could get traffic too early. On EKS, a pod only joins the Service endpoints once its readiness probe passes. Fix options: send a custom health config to Cloud Map, or move to ECS Service Connect.
4. **A drift bug was found and fixed.** An empty `health_check_custom_config {}` block (left after removing the deprecated `failure_threshold`) was never sent to AWS, so every `terraform plan` wanted to replace the Cloud Map service. The block was removed so the code matches what's deployed.
5. **The IP lock works, and it is brittle.** When the operator's public IP changed mid-test, both ALBs and the EKS API stopped answering until `trusted_cidr` was updated and re-applied (the EKS Ingress reads it from the Terraform output). That's fine for a lab; real environments would use a VPN, an IP range or authentication.
6. **EKS has more moving parts.** It needs a Helm-installed controller with its own IAM role (IRSA), CoreDNS on Fargate and a kubeconfig. On ECS, AWS itself creates the load balancer links and service discovery.
7. **Network note.** The operator's network couldn't reach `aws.github.io`, where the Helm chart repository is hosted. The same chart file (aws-load-balancer-controller 3.8.0) was fetched from the official `aws/eks-charts` repository through the GitHub API. Its SHA-256 matched the digest in the published `index.yaml`. The repository's script is unchanged.

## Not tested

- An Availability Zone failure, or RDS/Valkey failover. Both data services are single-node by design.
- Load beyond about two requests per second.
- Rollout behaviour. Pod readiness gates on EKS and the circuit breaker on ECS are configured but weren't exercised.

## Files

| File | Contents |
| --- | --- |
| [terraform-apply.log](terraform-apply.log) | Full apply output; account ID and operator IP redacted |
| [install-eks.log](install-eks.log) | Load Balancer Controller install, Secret, manifests, rollouts |
| [ecs-state.txt](ecs-state.txt) / [eks-state.txt](eks-state.txt) | Services, tasks/pods, discovery and target health after deploy |
| [eks-fargate-sizes.txt](eks-fargate-sizes.txt) | Requested vs provisioned Fargate size per pod |
| `*-trial*.csv` | One row per request: UTC time, status, latency, error |
| `*-trial*-timeline.txt` | Kill time and every state change until recovery |
