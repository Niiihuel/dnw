#!/usr/bin/env bash
# Prueba en Linux lo que comparten la app y los widgets: el cifrado, los códigos, los dibujos y dos teléfonos contra el
# servidor de verdad. Solo necesita Docker.
set -euo pipefail
cd "$(dirname "$0")/.."
name=dnw-prueba-$$
trap 'docker rm -f $name-{server,files,db} >/dev/null 2>&1; docker network rm $name >/dev/null 2>&1' EXIT
export DB_PASSWORD=prueba ACCESS=GK$(openssl rand -hex 12) SECRET=$(openssl rand -hex 32)
APNS_KEY_BASE64=$(openssl ecparam -genkey -name prime256v1 -noout | openssl pkcs8 -topk8 -nocrypt | base64 | tr -d '\n')

# Lo que más pesa se baja mientras arranca el resto.
(docker image inspect swift:6.4 || docker pull -q swift:6.4) >/dev/null 2>&1 & image=$!
docker build -q -t dnw-server server >/dev/null
docker network create "$name" >/dev/null
docker run -d --name "$name-db" --network "$name" --network-alias db --tmpfs /var/lib/postgresql -e POSTGRES_DB=dnw -e POSTGRES_PASSWORD=$DB_PASSWORD postgres:18-alpine >/dev/null
docker run -d --name "$name-files" --network "$name" --network-alias files --tmpfs /data -v "$PWD/server/garage.toml:/etc/garage.toml:ro" \
  -e GARAGE_RPC_SECRET="$(openssl rand -hex 32)" -e GARAGE_DEFAULT_BUCKET=dnw -e GARAGE_DEFAULT_ACCESS_KEY=$ACCESS -e GARAGE_DEFAULT_SECRET_KEY=$SECRET \
  dxflrs/garage:v2.6.0 /garage server --single-node --default-bucket >/dev/null
for _ in $(seq 120); do docker exec "$name-db" pg_isready -q -h 127.0.0.1 && break; sleep 0.25; done
docker run --rm --network "$name" -e DATABASE_URL=postgres://postgres:$DB_PASSWORD@db/dnw -e DB_APP_PASSWORD=$DB_PASSWORD dnw-server bun src/migrate.ts
docker run -d --init --name "$name-server" --network "$name" --network-alias server -e DATABASE_URL=postgres://app:$DB_PASSWORD@db/dnw \
  -e PUBLIC_URL=http://server:3000 -e MAX_SPACES=100 -e FILES_ENDPOINT=http://files:3900 -e FILES_BUCKET=dnw -e FILES_ACCESS_KEY=$ACCESS -e FILES_SECRET_KEY=$SECRET \
  -e APP_BUNDLE_ID=x -e APNS_TEAM_ID=x -e APNS_KEY_ID=x -e APNS_KEY_BASE64="$APNS_KEY_BASE64" dnw-server >/dev/null
for _ in $(seq 120); do docker exec "$name-server" wget -qO /dev/null http://127.0.0.1:3000/health 2>/dev/null && break; sleep 0.25; done

# Lo compilado queda en un volumen: la segunda vez tarda segundos. Los dibujos no usan el servidor: se prueban a la vez.
wait $image || true
docker run --rm --network "$name" --memory 3500m -e DNW_SERVER=http://server:3000 -v "$PWD/ios/Packages:/src:ro" -v dnw-swift:/work swift:6.4 bash -c '
  cp -a /src/. /work/ && cd /work
  (cd DrawingKit && swift test --jobs 2) >/tmp/dibujos.log 2>&1 & drawings=$!
  (cd CoreKit && swift test --jobs 4); core=$?
  wait $drawings; drawn=$?
  cat /tmp/dibujos.log
  exit $((core | drawn))' || { docker logs --tail 30 "$name-server"; exit 1; }
