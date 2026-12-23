#!/usr/bin/env bash
# Crea .env, con contraseñas al azar y la clave de avisos de Apple, y la carpeta de las copias.
#   bash setup.sh ~/Descargas/AuthKey_XXXXXXXXXX.p8 <Team ID>
set -euo pipefail
[[ $# == 2 && ${1##*/} =~ ^AuthKey_[A-Z0-9]{10}\.p8$ && $2 =~ ^[A-Z0-9]{10}$ ]] || { echo "Uso: bash setup.sh <ruta a AuthKey_XXXXXXXXXX.p8> <Team ID>" >&2; exit 2; }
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
# La dirección que ven los teléfonos. Se cambia cuando el servidor tiene la suya: README, paso 2.
PUBLIC_URL=http://localhost:8420
BACKUP_KEY=$(openssl rand -base64 32)
BACKUP_USER=$(id -u):$(id -g)
ENV
mkdir -p copias
echo "Listo: .env creado. Guardá una copia en un lugar seguro; sin él no se pueden abrir los datos ni las copias."
