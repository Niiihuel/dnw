#!/usr/bin/env bash
# Recorre la app en el simulador y guarda capturas. Antes hay que levantar el servidor: scripts/mac-server.sh.
#   bash scripts/simulator.sh <carpeta para las capturas>
set -euo pipefail
cd "$(dirname "$0")/.."
phone=$(xcrun simctl list devices available --json | python3 -c '
import json, sys
runtimes = json.load(sys.stdin)["devices"]
phones = [(name, phone["udid"]) for name in runtimes for phone in runtimes[name] if ".iOS-" in name and phone["name"] == "iPhone 17"]
print(max(phones)[1])')
mkdir -p "$1"
xcrun simctl bootstatus "$phone" -b
# Una cara de mentira, para probar el bloqueo.
xcrun simctl spawn "$phone" notifyutil -s com.apple.BiometricKit.enrollmentChanged 1
xcrun simctl spawn "$phone" notifyutil -p com.apple.BiometricKit.enrollmentChanged
# Firma local: sin ella el simulador no aplica el App Group. Sigue después de un error para mostrarlos todos en una corrida.
# En pantalla queda cada paso de la prueba con su hora; todo lo demás, en el registro.
TEST_RUNNER_CAPTURAS=$(cd "$1" && pwd) xcodebuild test -IDEBuildingContinueBuildingAfterErrors=YES -project ios/DNW.xcodeproj -scheme DNW \
  -destination "id=$phone" -derivedDataPath "$(mktemp -d)" CODE_SIGN_IDENTITY=- 2>&1 |
  tee "$1/registro.txt" | grep --line-buffered -E "(error|warning): |^ +t = +[0-9.]+s [^ ]|^Test Case|\*\* "
