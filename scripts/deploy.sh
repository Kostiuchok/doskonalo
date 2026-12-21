#!/usr/bin/env bash
# Deploys ready images to production. Never builds, never touches db, volumes,
# Caddy, the dddcore_default network or other projects.
#
# Usage: deploy.sh <commit-sha> [ghcr-user]   (GHCR token on stdin, may be empty
#        when the images for that SHA are already on the server)
set -Eeuo pipefail

APP_DIR=/root/doskonalo
REGISTRY=ghcr.io/kostiuchok
SERVICES=(directus www)
LEGACY=docker-compose.pre-ghcr.yml

sha=${1:-}
user=${2:-}
[[ $sha =~ ^[0-9a-f]{40}$ ]] || { echo "ERROR: full commit SHA required"; exit 2; }
token=""
[ -t 0 ] || IFS= read -r token || true

cd "$APP_DIR"
exec 9>.deploy.lock
flock -n 9 || { echo "ERROR: another doskonalo deploy is running"; exit 1; }

# Throwaway Docker config: /root/.docker/config.json is shared with other projects.
DOCKER_CONFIG=$(mktemp -d)
export DOCKER_CONFIG
trap 'rm -rf "$DOCKER_CONFIG"' EXIT
if [ -n "$token" ]; then
  printf '%s' "$token" | docker login ghcr.io -u "$user" --password-stdin >/dev/null
fi

compose() { IMAGE_TAG=$1 docker compose -f docker-compose.prod.yml "${@:2}"; }

ensure_images() {
  local s
  for s in "${SERVICES[@]}"; do
    docker image inspect "$REGISTRY/doskonalo-$s:$1" >/dev/null 2>&1 \
      || docker pull -q "$REGISTRY/doskonalo-$s:$1"
  done
}

start() { compose "$1" up -d --no-build --no-deps --pull never "${SERVICES[@]}"; }

healthy() {
  local i
  for ((i = 0; i < 40; i++)); do
    if docker exec doskonalo-directus-1 node -e \
        "fetch('http://127.0.0.1:8055/server/health').then(r=>process.exit(r.status===200?0:1)).catch(()=>process.exit(1))" 2>/dev/null \
      && docker exec doskonalo-www-1 wget -q -T 3 -O /dev/null http://127.0.0.1/healthz 2>/dev/null; then
      return 0
    fi
    sleep 3
  done
  return 1
}

current=$(cat .deployed_sha 2>/dev/null || true)
[ -n "$current" ] || [ -f "$LEGACY" ] || cp docker-compose.yml "$LEGACY"

disk=$(df -P / | awk 'NR==2 {sub("%", "", $5); print $5}')
[ "$disk" -lt 85 ] || { echo "ERROR: disk ${disk}% used, refusing to pull"; exit 1; }

echo "Deploying $sha (current: ${current:-pre-GHCR setup})"
ensure_images "$sha"

if start "$sha" && healthy; then
  if [ "$current" != "$sha" ]; then
    [ -z "$current" ] || echo "$current" > .previous_sha
    echo "$sha" > .deployed_sha
  fi
  echo "Health check passed: $sha"
else
  echo "ERROR: $sha is unhealthy, rolling back"
  docker logs doskonalo-directus-1 --tail 30 || true
  docker logs doskonalo-www-1 --tail 10 || true
  if [ -n "$current" ]; then
    ensure_images "$current"
    start "$current"
  else
    docker compose -p doskonalo -f "$LEGACY" up -d --no-build --no-deps "${SERVICES[@]}"
  fi
  if healthy; then echo "Rolled back to ${current:-pre-GHCR setup}"; else echo "ERROR: ROLLBACK IS UNHEALTHY TOO"; fi
  exit 1
fi

# Remove only this project's own old images; keep the current and previous SHA.
previous=$(cat .previous_sha 2>/dev/null || true)
for s in "${SERVICES[@]}"; do
  docker images "$REGISTRY/doskonalo-$s" --format '{{.Tag}}' | while read -r tag; do
    case "$tag" in "$sha" | "$previous" | "<none>") ;; *) docker image rm "$REGISTRY/doskonalo-$s:$tag" || true ;; esac
  done
done
