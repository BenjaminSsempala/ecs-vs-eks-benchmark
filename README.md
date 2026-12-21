# ShopNow: local application

This is the local first step of the ECS/EKS comparison. The frontend proxies `/api/products` to the backend. The backend reads three seeded products from PostgreSQL and increments a Valkey (Redis-compatible) counter on every successful catalogue request. A dependency failure returns HTTP 503. The backend `/health` endpoint checks both dependencies; the frontend `/health` checks the frontend process only.

## Architecture

![ShopNow architecture](docs/architecture.png)

The same frontend and backend run on ECS Fargate (left) and EKS Fargate (right) in one VPC in eu-west-1. Each has its own public ALB, open only to the operator's IP, and both share one RDS PostgreSQL instance and one ElastiCache Valkey cluster in the private subnets, with a separate database and counter key per platform. The source is [docs/architecture.puml](docs/architecture.puml).

## Run locally

Requires Docker Engine and Docker Compose. From this directory:

```sh
docker compose up --build
```

Open http://localhost:8080. Refresh the catalogue to see the counter increase. In another terminal, inspect services with `docker compose ps` and stop them with `docker compose down`. `docker compose down -v` additionally deletes the local PostgreSQL data. PostgreSQL initialization runs only when its volume is first created. Redis data is intentionally ephemeral.

To exercise the API through the frontend, run `curl http://localhost:8080/api/products`. Run the backend's dependency-isolated tests with `node app/backend/server.test.js`.

The Compose database password is for local development only. PostgreSQL and Valkey will be replaced by managed services for AWS; the AWS deployment must supply secure credentials and connections. This local setup is not a production security configuration.

## AWS foundation

The Terraform foundation and its setup/cleanup instructions are in [infra/README.md](infra/README.md). The application deployment requires the images and separate databases to be prepared.

The recovery-test instructions and result template are in [WALKTHROUGH.md](WALKTHROUGH.md). AWS resources incur charges until they are deleted.
