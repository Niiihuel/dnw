#!/usr/bin/env bash
# Genera ios/DNW.xcodeproj con una versión fija y verificada de XcodeGen.
set -euo pipefail
cd "$(dirname "$0")/.."
tools=$(mktemp -d)
curl -fsSL -o "$tools/xcodegen.zip" https://github.com/yonaskolb/XcodeGen/releases/download/2.49.1/xcodegen.zip
echo "85a9fc411a8d0c1679093b9cd56f6cc4d6b360758eb8a0819cc730e10730f63b  $tools/xcodegen.zip" | shasum -a 256 -c -
unzip -q "$tools/xcodegen.zip" -d "$tools"
"$tools/xcodegen/bin/xcodegen" generate --spec ios/project.yml
