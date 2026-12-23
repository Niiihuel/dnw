#!/usr/bin/env bash
# Corre las pruebas contra un PostgreSQL descartable. Solo necesita Docker y Bun.
set -euo pipefail
cd "$(dirname "$0")"
db=$(docker run -d --rm --tmpfs /var/lib/postgresql -e POSTGRES_PASSWORD=prueba -p 127.0.0.1::5432 postgres:18-alpine)
trap 'docker stop -t 0 "$db" >/dev/null' EXIT
for _ in $(seq 120); do docker exec "$db" pg_isready -q -h 127.0.0.1 && break; sleep 0.25; done
TEST_DATABASE_URL="postgres://postgres:prueba@$(docker port "$db" 5432/tcp | head -1)/postgres" bun test "$@"
