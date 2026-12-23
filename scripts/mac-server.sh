#!/usr/bin/env bash
# Levanta el servidor en la Mac de GitHub, sin Docker, en http://localhost:3000. Queda andando hasta que termina la corrida.
set -euo pipefail
cd "$(dirname "$0")/.."
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
brew install --quiet postgresql@18 >/dev/null
npm install --silent --global bun@1.4.5
(cd server && bun install --frozen-lockfile --silent)

data=$(mktemp -d) bin=$(brew --prefix postgresql@18)/bin
"$bin/initdb" -D "$data" -U postgres --auth=trust --locale=C --encoding=UTF8 >/dev/null
"$bin/pg_ctl" -D "$data" -o "-p 5499 -k /tmp" -l "$data/log" -w start >/dev/null
"$bin/createdb" -h localhost -p 5499 -U postgres dnw

key=$(openssl ecparam -genkey -name prime256v1 -noout | openssl pkcs8 -topk8 -nocrypt | base64 | tr -d '\n')
(cd server && DATABASE_URL=postgres://postgres@localhost:5499/dnw DB_APP_PASSWORD=prueba bun src/migrate.ts)
nohup bun scripts/files.ts >"$data/files.log" 2>&1 &
cd server
DATABASE_URL=postgres://app:prueba@localhost:5499/dnw PUBLIC_URL=http://localhost:3000 MAX_SPACES=100 \
  FILES_ENDPOINT=http://localhost:3900 FILES_BUCKET=dnw FILES_ACCESS_KEY=prueba FILES_SECRET_KEY=prueba \
  APP_BUNDLE_ID=x APNS_TEAM_ID=x APNS_KEY_ID=x APNS_KEY_BASE64=$key nohup bun src/index.ts >"$data/server.log" 2>&1 &
for _ in $(seq 60); do curl -fsS -o /dev/null http://localhost:3000/health 2>/dev/null && exit; sleep 0.5; done
cat "$data/server.log" "$data/files.log"
exit 1
