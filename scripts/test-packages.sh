#!/usr/bin/env bash
# Prueba los dos paquetes a la vez: los dibujos no necesitan el servidor. CoreKit lo busca en DNW_SERVER.
#   bash scripts/test-packages.sh <carpeta de los paquetes> [opciones de swift test]
cd "$1" || exit
shift
log=$(mktemp)
(cd DrawingKit && swift test "$@") >"$log" 2>&1 & drawings=$!
(cd CoreKit && swift test "$@"); core=$?
wait $drawings; drawn=$?
cat "$log"
exit $((core | drawn))
