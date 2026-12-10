#!/usr/bin/env bash
# Usage: scripts/deploy.sh ENV TAG [extra helm args...]
# Deploys the chart, smoke-tests /health, rolls back if the smoke test fails.
set -euo pipefail

ENV="${1:-}"
TAG="${2:-}"
[[ $# -ge 2 ]] && shift 2 || true
IMAGE_REPO="${IMAGE_REPO:-ghcr.io/wittydavid/ship-it}"

case "$ENV" in
  staging) PORT=18080 ;;
  production) PORT=18081 ;;
  *) echo "usage: $0 staging|production TAG [helm args...]" >&2; exit 1 ;;
esac
[[ -n "$TAG" ]] || { echo "TAG must not be empty" >&2; exit 1; }

ctx="$(kubectl config current-context)"
[[ "$ctx" == "ship-it" ]] || { echo "refusing to run: kube context is '$ctx', expected 'ship-it'" >&2; exit 1; }

cd "$(dirname "$0")/.."

kubectl create namespace "$ENV" --dry-run=client -o yaml | kubectl apply -f - >/dev/null

# DB password lives only in the cluster; generated once, never printed.
if ! kubectl -n "$ENV" get secret ship-it-db >/dev/null 2>&1; then
  kubectl -n "$ENV" create secret generic ship-it-db \
    --from-literal=password="$(openssl rand -hex 16)" >/dev/null
fi

helm upgrade --install ship-it deploy/helm/ship-it -n "$ENV" \
  -f "deploy/envs/$ENV.yaml" \
  --set image.repository="$IMAGE_REPO" \
  --set image.tag="$TAG" \
  --rollback-on-failure --wait=watcher --timeout 3m "$@"

# Smoke test through a temporary port-forward.
kubectl -n "$ENV" port-forward svc/ship-it "$PORT:80" >/dev/null 2>&1 &
PF_PID=$!
trap 'kill "$PF_PID" 2>/dev/null || true' EXIT

smoke_ok() {
  local body code version
  for _ in $(seq 1 10); do
    body="$(mktemp)"
    code="$(curl -s -o "$body" -w '%{http_code}' "http://localhost:$PORT/health" || true)"
    version="$(jq -r .version "$body" 2>/dev/null || true)"
    rm -f "$body"
    [[ "$code" == "200" && "$version" == "$TAG" ]] && return 0
    sleep 2
  done
  return 1
}

if ! smoke_ok; then
  echo "smoke test FAILED for $ENV (expected 200 and version=$TAG); rolling back" >&2
  helm rollback ship-it -n "$ENV" --wait
  exit 1
fi

REV="$(helm status ship-it -n "$ENV" -o json | jq -r .version)"
echo "OK env=$ENV tag=$TAG revision=$REV"
