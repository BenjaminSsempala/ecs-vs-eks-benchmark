# EKS manifests

Applied in order by `scripts/install-eks.sh`, which fills the `${...}` placeholders with `envsubst`. Do not apply them with placeholders intact.

| File | What it creates |
| --- | --- |
| `00-namespace.yaml` | The `shopnow` namespace; the EKS Fargate profile runs every pod in it on Fargate |
| `10-backend.yaml` | Backend Deployment (2 pods) and its ClusterIP Service `backend` |
| `20-frontend.yaml` | Frontend Deployment (2 pods) and its Service `frontend` |
| `30-ingress.yaml` | Ingress that the AWS Load Balancer Controller turns into an internet-facing ALB |

```mermaid
flowchart TB
  user([Browser, trusted IP]) -->|HTTP :80| alb[ALB]
  lbc[Load Balancer Controller] -. creates from 30-ingress .-> alb
  subgraph ns[namespace shopnow on Fargate]
    fsvc[Service frontend :80] --> fe[frontend pods x2 :8080]
    bsvc[Service backend :3000] --> be[backend pods x2 :3000]
  end
  alb -->|pod IPs| fsvc
  fe -->|backend.shopnow.svc.cluster.local| bsvc
  be -->|TLS| rds[(RDS PostgreSQL<br/>shopnow_eks)]
  be -->|TLS| valkey[(ElastiCache Valkey<br/>eks counter key)]
```

They expect the AWS Load Balancer Controller, images pushed to ECR, a seeded `shopnow_eks` database and a Kubernetes Secret `shopnow-db` holding the RDS password. The install script provides the controller and the Secret.

The backend uses TLS to Valkey with its own counter key. Readiness checks `/health` (database and Valkey) and liveness checks `/live` (process only). Requests equal limits because Fargate sizes each pod from its requests. The Ingress only accepts the operator's trusted CIDR. Never commit a generated Secret manifest.
