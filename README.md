# ship-it: a delivery pipeline

A small FastAPI service (`GET /health` checks the DB and returns the version, which is the commit SHA; `GET /items`) backed by Postgres, plus the pipeline that takes a commit to a running "production". CI tests and builds an image tagged with the full commit SHA. Helm deploys that exact image to a local minikube cluster, one namespace per environment. A deploy only counts once the new version is healthy, otherwise it rolls back. Production gets the same image that ran in staging, behind a manual gate.

```
push to main
   |
   v
CI (GitHub Actions): pytest (Docker test stage) -> build runtime image -> push
   |
   v
ghcr.io/wittydavid/ship-it:<full commit sha>      (immutable tag, no "latest")
   |
   v   make deploy ENV=staging TAG=<sha>
staging  --- health gate: readiness probe + helm --rollback-on-failure --wait
   |                     + smoke test (HTTP 200 and version == TAG)
   v   make promote   (checks staging is healthy, you type the tag)
production  (same image, no rebuild, same health gate)
```

## Prerequisites

docker, minikube, kubectl, helm >= 4 (needs `--rollback-on-failure`), jq, make, curl, openssl. Run `make help` to list targets.

## Quickstart

```bash
make cluster                      # minikube profile "ship-it" (kube context "ship-it")
make test                         # optional: unit tests in Docker
make lint                         # optional: helm lint + render both envs

# 1. Get the SHA of the image CI pushed: run summary of the CI workflow on main,
#    or `git rev-parse HEAD` for the commit you pushed.
SHA=<full commit sha>

# 2. Deploy to staging (creates namespace and DB secret on first run)
make deploy ENV=staging TAG=$SHA

# 3. Check it by hand
kubectl -n staging port-forward svc/ship-it 8080:80 &
curl -s localhost:8080/health     # {"status":"ok", "version":"<sha>", ...}
kill %1

# 4. Promote the exact same tag to production (type the tag to confirm)
make promote

make status                       # pods in both namespaces
make history ENV=production       # last 5 helm revisions
```

If the GHCR package is private, make it public or add an image pull secret. `scripts/*.sh` refuse to run unless the kube context is `ship-it`.

## Rollback

**Automatic.** Every deploy runs `helm upgrade --install --rollback-on-failure --wait=watcher --timeout 3m`, so Helm reverts if the new pods never become ready. After that `scripts/deploy.sh` smoke-tests `/health` (HTTP 200 and `version == TAG`) and runs `helm rollback` if that fails. Demo with a bad release (`make deploy` takes no extra args, so call the script):

```bash
scripts/deploy.sh staging $SHA --set failHealth=true
# /health returns 500 -> readiness fails -> Helm rolls back; the previous version keeps serving
make history ENV=staging
```

**Manual.** Revert to the previous revision, or to a specific one, and print the version now served:

```bash
make rollback ENV=production            # previous revision
make rollback ENV=production REV=3      # specific revision from `make history`
```

## Secrets

The DB password is the k8s Secret `ship-it-db`. `scripts/deploy.sh` generates it in-cluster on the first deploy (`openssl rand`). It is never in git, the chart or the image. The chart only references it (`db.secretName`).

## Repo layout

```
app/                    FastAPI service (main.py)
tests/                  pytest, run in the Dockerfile `test` stage
Dockerfile              stages: base, test (runs pytest), runtime (non-root)
.github/workflows/ci.yml  test + build + push on main; chart lint
deploy/helm/ship-it/    chart: deployment, service, postgres, values.yaml
deploy/envs/            per-env overrides: staging.yaml, production.yaml
scripts/deploy.sh       deploy + health gate + auto rollback
scripts/promote.sh      staging -> production behind a manual gate
scripts/rollback.sh     manual rollback + verify
Makefile                entry points (cluster, test, lint, deploy, promote, rollback, history, status)
```

## Scaling to many customer environments

The brief says the same pipeline later deploys to many separate customer environments, each with its own DB and config. The design already points that way: one chart, config only in values files, image identified only by SHA.

- One values file per customer (`deploy/envs/<customer>.yaml`), same pattern as staging and production.
- One namespace per customer on a shared cluster, or one cluster per customer where isolation requires it. The release name stays `ship-it`.
- `postgres.enabled=false` plus a managed DB per customer: set `db.host`/`db.name`/`db.user` in that customer's values (the chart fails fast if `db.host` is missing). See `deploy/envs/customer-example.yaml`.
- Secrets from an external secret manager (External Secrets Operator or similar) instead of the in-cluster generation used here.
- GitOps (Argo CD or Flux): the environments repo pins a SHA per customer, and a promotion is a PR that bumps the tag. This fans the same build out to N environments with an audit trail and drift correction.

## Trade-offs and next steps

- Deploys run from the laptop against local minikube because CI cannot reach it. The real setup is GitHub Environments with required reviewers (the manual gate in CI) or GitOps. `make promote` stands in for that gate.
- No DB migration tool yet; the app creates its schema at startup. Add Alembic or similar, run as a pre-deploy Job.
- Postgres runs in-cluster (a single instance with a PVC) for local use only. Use a managed DB elsewhere.
- Plain rolling update. No canary or blue-green, and the smoke test is one endpoint.
- No image signing, SBOM or vulnerability scanning (cosign, Trivy would fit in CI).
- No observability: add metrics, structured logs and alerts on the readiness and error rate.
- Deploy ports 18080/18081 are fixed for the smoke test, so two deploys of the same env cannot run in parallel.
