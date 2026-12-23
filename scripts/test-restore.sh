#!/usr/bin/env bash
# Simulacro: levanta todo con Docker Compose, manda un dibujo, pierde el servidor entero y vuelve desde la copia.
# Trabaja en una carpeta aparte y con otros nombres: no toca el servidor de verdad, sus datos ni sus copias.
set -euo pipefail
cd "$(dirname "$0")/.."
folder=$(mktemp -d)
export COMPOSE_PROJECT_NAME=dnw-simulacro
trap 'docker compose down --volumes --timeout 1 >/dev/null 2>&1; rm -rf "$folder"' EXIT
mkdir "$folder/server" && cp -r docker-compose.yml setup.sh "$folder"
cp -r server/{src,migrations,Dockerfile,.dockerignore,package.json,bun.lock,garage.toml} "$folder/server"
cd "$folder"
sed -i.bak 's/8420/18420/' docker-compose.yml setup.sh
openssl ecparam -genkey -name prime256v1 -noout | openssl pkcs8 -topk8 -nocrypt > AuthKey_AAAAAAAAAA.p8
bash setup.sh AuthKey_AAAAAAAAAA.p8 AAAAAAAAAA
docker compose up --detach --build --wait --wait-timeout 120 --quiet-pull

token=$(openssl rand -base64 32)
id() { cat /proc/sys/kernel/random/uuid; }
call() { curl -fsS -X "$1" -H "authorization: Bearer $token" -H 'content-type: application/json' "http://localhost:18420$2" "${@:3}"; }
drawing=$(id)
call POST /spaces -d "{\"space\":\"$(id)\",\"user\":\"$(id)\",\"device\":\"$(id)\",\"reader\":\"$(openssl rand -base64 32)\"}"
links=$(call POST "/drawings/$drawing")
for piece in preview document; do curl -fsS -X PUT --data-binary "un $piece" "$(sed -E "s/.*\"$piece\":\"([^\"]+)\".*/\1/" <<<"$links")"; done
call POST "/drawings/$drawing/sent"
before=$(call GET '/changes?since=0')

docker compose restart --timeout 1 backup
for _ in $(seq 60); do [[ -n $(find copias -path "*$drawing/document") ]] && break; sleep 0.5; done
docker compose down --volumes --timeout 1
docker compose run --rm backup bun src/backup.ts restore
docker compose up --detach --wait --wait-timeout 60

[[ $(call GET '/changes?since=0') == "$before" ]] || { echo "✗ Lo que ve el teléfono no es lo mismo que antes."; exit 1; }
link=$(call GET "/drawings/$drawing" | sed -E 's/.*"document":"([^"]+)".*/\1/')
[[ $(curl -fsS "$link") == "un document" ]] || { echo "✗ El dibujo no volvió."; exit 1; }
echo "✔ Se perdió todo y volvió igual, con la misma sesión y el mismo dibujo."
