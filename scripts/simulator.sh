#!/usr/bin/env bash
# Compila para el simulador, abre la app y guarda capturas: sin avisos, con avisos en modo oscuro, y con la letra más grande.
#   bash scripts/simulator.sh <carpeta para las capturas>
set -euo pipefail
cd "$(dirname "$0")/.."
out=$1 app=io.github.niiihuel.dnw build=$(mktemp -d)
mkdir -p "$out"

phone=$(xcrun simctl list devices available --json | python3 -c '
import json, sys
runtimes = json.load(sys.stdin)["devices"]
phones = [(name, phone["udid"]) for name in runtimes for phone in runtimes[name] if ".iOS-" in name and phone["name"] == "iPhone 17"]
print(max(phones)[1])')
xcrun simctl boot "$phone"
# Firma local: sin ella el simulador no aplica el App Group. Sigue después de un error para mostrarlos todos en una corrida.
xcodebuild build -quiet -IDEBuildingContinueBuildingAfterErrors=YES -project ios/DNW.xcodeproj -scheme DNW -destination "id=$phone" -derivedDataPath "$build" CODE_SIGN_IDENTITY=-
xcrun simctl bootstatus "$phone" -b >/dev/null
xcrun simctl install "$phone" "$build/Build/Products/Debug-iphonesimulator/DNW.app"

capture() {
  xcrun simctl launch --terminate-running-process "$phone" "$app" -AppleLanguages '(es-AR)' -AppleLocale es_AR >/dev/null
  sleep 10  # la primera vez que abre una app, el simulador de GitHub tarda
  xcrun simctl io "$phone" screenshot "$out/$1.png" 2>/dev/null
}
capture 1-sin-avisos

# Lo que habrían escrito el widget y la extensión de notificaciones.
group=$(xcrun simctl get_app_container "$phone" "$app" "group.$app")
mkdir -p "$group/test-pushes"
printf 'aa11' > "$group/widget-token"
now=$(($(date +%s) * 1000))
for push in "60000 800 2100" "1860000 1200 754000" "3660000 640 -"; do
  read -r ago arrival widget <<<"$push"
  sent=$((now - ago))
  printf '%s' $((sent + arrival)) > "$group/test-pushes/$sent.arrived"
  [[ $widget == - ]] || printf '%s' $((sent + widget)) > "$group/test-pushes/$sent.shown"
done
xcrun simctl ui "$phone" appearance dark
capture 2-con-avisos-oscuro
xcrun simctl ui "$phone" appearance light
xcrun simctl ui "$phone" content_size accessibility-extra-extra-extra-large
capture 3-letra-mas-grande
