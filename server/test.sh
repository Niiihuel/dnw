#!/usr/bin/env bash
# Corre las pruebas contra un PostgreSQL y un Garage descartables. Solo necesita Docker y Bun.
set -euo pipefail
cd "$(dirname "$0")"
export TEST_FILES_ACCESS_KEY=GK$(openssl rand -hex 12) TEST_FILES_SECRET_KEY=$(openssl rand -hex 32)
db=$(docker run -d --rm --tmpfs /var/lib/postgresql -e POSTGRES_PASSWORD=prueba -p 127.0.0.1::5432 postgres:18-alpine)
trap 'docker stop -t 0 "$db" ${files:-} >/dev/null' EXIT
files=$(docker run -d --rm --tmpfs /data -v "$PWD/garage.toml:/etc/garage.toml:ro" -e GARAGE_RPC_SECRET="$(openssl rand -hex 32)" \
  -e GARAGE_DEFAULT_BUCKET=dnw -e GARAGE_DEFAULT_ACCESS_KEY="$TEST_FILES_ACCESS_KEY" -e GARAGE_DEFAULT_SECRET_KEY="$TEST_FILES_SECRET_KEY" \
  -p 127.0.0.1::3900 dxflrs/garage:v2.6.0 /garage server --single-node --default-bucket)
export TEST_FILES_ENDPOINT="http://$(docker port "$files" 3900/tcp | head -1)"
for _ in $(seq 120); do docker exec "$db" pg_isready -q -h 127.0.0.1 && break; sleep 0.25; done
for _ in $(seq 120); do docker exec "$files" /garage bucket info dnw >/dev/null 2>&1 && break; sleep 0.25; done
TEST_DATABASE_URL="postgres://postgres:prueba@$(docker port "$db" 5432/tcp | head -1)/postgres" bun test "$@"
