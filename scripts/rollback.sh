#!/usr/bin/env bash
# Usage: scripts/rollback.sh ENV [REVISION]
# Rolls back to REVISION (default: previous) and prints the version now served.
set -euo pipefail

ENV="${1:-}"
REVISION="${2:-}"
case "$ENV" in
  staging) PORT=18080 ;;
  production) PORT=18081 ;;
  *) echo "usage: $0 staging|production [REVISION]" >&2; exit 1 ;;
esac

ctx="$(kubectl config current-context)"
[[ "$ctx" == "ship-it" ]] || { echo "refusing to run: kube context is '$ctx', expected 'ship-it'" >&2; exit 1; }

helm history ship-it -n "$ENV" --max 5
# REVISION intentionally unquoted: empty means "previous revision".
helm rollback ship-it ${REVISION:+"$REVISION"} -n "$ENV" --wait

kubectl -n "$ENV" port-forward svc/ship-it "$PORT:80" >/dev/null 2>&1 &
PF_PID=$!
trap 'kill "$PF_PID" 2>/dev/null || true' EXIT
for _ in $(seq 1 10); do
  if out="$(curl -sf "http://localhost:$PORT/health")"; then
    echo "OK env=$ENV serving version=$(echo "$out" | jq -r .version)"
    exit 0
  fi
  sleep 2
done
echo "rolled back, but /health did not return 200" >&2
exit 1
