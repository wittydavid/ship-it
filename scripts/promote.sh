#!/usr/bin/env bash
# Usage: scripts/promote.sh
# Promotes the exact tag running in staging to production, behind a manual gate.
set -euo pipefail

PORT=18080
cd "$(dirname "$0")/.."

ctx="$(kubectl config current-context)"
[[ "$ctx" == "ship-it" ]] || { echo "refusing to run: kube context is '$ctx', expected 'ship-it'" >&2; exit 1; }

TAG="$(helm get values ship-it -n staging -o json | jq -r .image.tag)"
[[ -n "$TAG" && "$TAG" != "null" ]] || { echo "no tag found in staging release" >&2; exit 1; }

kubectl -n staging port-forward svc/ship-it "$PORT:80" >/dev/null 2>&1 &
PF_PID=$!
trap 'kill "$PF_PID" 2>/dev/null || true' EXIT

ok=""
for _ in $(seq 1 10); do
  body="$(mktemp)"
  code="$(curl -s -o "$body" -w '%{http_code}' "http://localhost:$PORT/health" || true)"
  version="$(jq -r .version "$body" 2>/dev/null || true)"
  rm -f "$body"
  if [[ "$code" == "200" && "$version" == "$TAG" ]]; then ok=1; break; fi
  sleep 2
done
[[ -n "$ok" ]] || { echo "staging is not healthy on $TAG; refusing to promote" >&2; exit 1; }

echo "Staging is healthy and running: $TAG"
read -r -p "Type the tag to promote to production: " ANSWER
[[ "$ANSWER" == "$TAG" ]] || { echo "tag mismatch; aborting" >&2; exit 1; }

# Same image, no rebuild.
scripts/deploy.sh production "$TAG"
