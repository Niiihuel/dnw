#!/usr/bin/env bash
# Crea .env con contraseñas al azar, la clave de avisos de Apple y la dirección del servidor.
#   bash setup.sh ~/Descargas/AuthKey_XXXXXXXXXX.p8 <Team ID> https://mi-servidor.ejemplo
set -euo pipefail
[[ $# == 3 && ${1##*/} =~ ^AuthKey_[A-Z0-9]{10}\.p8$ && $2 =~ ^[A-Z0-9]{10}$ && $3 =~ ^https?://[^/]+$ ]] \
  || { echo "Uso: bash setup.sh <ruta a AuthKey_XXXXXXXXXX.p8> <Team ID> <dirección, sin barra al final>" >&2; exit 2; }
key_id=$(basename "$1" .p8)
openssl pkey -in "$1" -noout 2>/dev/null || { echo "$1 no es una clave .p8 válida." >&2; exit 1; }
key=$(base64 < "$1" | tr -d '\n')
cd "$(dirname "$0")"
[[ ! -e .env ]] || { echo "Ya existe .env y no lo toco: tiene las contraseñas de los datos guardados." >&2; exit 1; }
umask 077
cat > .env <<ENV
DB_OWNER_PASSWORD=$(openssl rand -hex 32)
DB_APP_PASSWORD=$(openssl rand -hex 32)
FILES_RPC_SECRET=$(openssl rand -hex 32)
FILES_ACCESS_KEY=GK$(openssl rand -hex 12)
FILES_SECRET_KEY=$(openssl rand -hex 32)
APNS_TEAM_ID=$2
APNS_KEY_ID=${key_id#AuthKey_}
APNS_KEY_BASE64=$key
PUBLIC_URL=$3
ENV
echo "Listo: .env creado. Guardá una copia en un lugar seguro; sin él no se pueden abrir los datos."
