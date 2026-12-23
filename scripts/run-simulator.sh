#!/usr/bin/env bash
# Build, install and launch the app on an iOS Simulator.
# Usage: scripts/run-simulator.sh ["iPhone 18 Pro"]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEVICE="${1:-iPhone 18 Pro}"
DERIVED="${TMPDIR:-/tmp}/WavPubDerivedData"

echo "构建 WavPub（${DEVICE}）…"
xcodebuild -project "$ROOT/apps/ios/WavPub.xcodeproj" -scheme WavPub \
  -configuration Debug -destination "platform=iOS Simulator,name=$DEVICE" \
  -derivedDataPath "$DERIVED" build CODE_SIGNING_ALLOWED=NO >/tmp/wavpub-build.log 2>&1 \
  || { tail -40 /tmp/wavpub-build.log; exit 1; }

xcrun simctl boot "$DEVICE" >/dev/null 2>&1 || true
open "$(xcode-select -p)/Applications/Simulator.app" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$DEVICE" -b >/dev/null

APP="$DERIVED/Build/Products/Debug-iphonesimulator/WavPub.app"
xcrun simctl install "$DEVICE" "$APP"
xcrun simctl launch --terminate-running-process "$DEVICE" pub.wav.companion
echo "已启动。App 直接访问 wav.pub，不需要本地目录服务或电脑常驻。"
