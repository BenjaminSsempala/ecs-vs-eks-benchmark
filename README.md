# ShopNow: local application

This is the local first step of the ECS/EKS comparison. The frontend proxies `/api/products` to the backend. The backend reads three seeded products from PostgreSQL and increments a Redis counter on every successful catalogue request. A dependency failure returns HTTP 503. The backend `/health` endpoint checks both dependencies; the frontend `/health` checks the frontend process only.

## Run locally

Requires Docker Engine and Docker Compose. From this directory:

```sh
docker compose up --build
```

Open http://localhost:8080. Refresh the catalogue to see the counter increase. In another terminal, inspect services with `docker compose ps` and stop them with `docker compose down`. `docker compose down -v` additionally deletes the local PostgreSQL data. PostgreSQL initialization runs only when its volume is first created. Redis data is intentionally ephemeral.

To exercise the API through the frontend, run `curl http://localhost:8080/api/products`. Run the backend's dependency-isolated tests with `node backend/server.test.js`.

The Compose database password is for local development only. PostgreSQL and Redis will be replaced by managed services for AWS; the AWS deployment must supply secure credentials and connections. This local setup is not a production security configuration.

## AWS foundation

The Terraform foundation and its setup/cleanup instructions are in [terraform/README.md](terraform/README.md). The application deployment requires the images and separate databases to be prepared.

The recovery-test instructions and result template are in [WALKTHROUGH.md](WALKTHROUGH.md). AWS resources incur charges until they are deleted.
