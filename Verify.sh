#!/bin/bash
# This is a simulator-only overlay; the real application bundle has already been built.
set -euo pipefail
devices=$(xcrun simctl list -j | python3 -c '
import json,sys
catalog=json.load(sys.stdin)
runtime=max((r for r in catalog["runtimes"] if r["isAvailable"] and "iOS-" in r["identifier"] and r["version"].startswith("18.")),key=lambda i:i["version"])
print(runtime["identifier"])
for model in ("iPhone 15","iPad Air 11-inch (M3)"):
    types=[d for d in catalog["devicetypes"] if d["name"]==model]
    if not types and "iPad" in model:
        types=[d for d in catalog["devicetypes"] if "iPad Air" in d["name"] and "M3" in d["name"]]
    if not types: raise RuntimeError(model+" simulator type missing")
    print(types[0]["identifier"])')
RUNTIME=$(echo "$devices"|sed -n '1p')
PHONE=$(xcrun simctl create "ZhidiPhone" "$(echo "$devices"|sed -n '2p')" "$RUNTIME")
PAD=$(xcrun simctl create "ZhidiPad" "$(echo "$devices"|sed -n '3p')" "$RUNTIME")
echo "$devices"
xcrun simctl boot "$PHONE"
python3 - <<'PY'
from pathlib import Path
p=Path("project.yml")
s=p.read_text()
assert "      - path: Phone.swift" in s
p.write_text(s.replace("      - path: Phone.swift","      - path: Phone.swift\n      - path: SimulatorCheck.swift\n      - path: Share.swift"))
p=Path("Phone.swift")
s=p.read_text()
assert "Pickup.clean();await session.start()" in s
p.write_text(s.replace("Pickup.clean();await session.start()","Pickup.clean();await session.start();await SimulatorCheck.run(session)"))
PY
xcodegen generate
xcodebuild -quiet -project Zhidi.xcodeproj -scheme Zhidi -configuration Release -destination "platform=iOS Simulator,id=$PHONE" -derivedDataPath ./Derived COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO build
run_test() {
local UDID=$1
echo "Device: $2"
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" Derived/Build/Products/Release-iphonesimulator/Zhidi.app
xcrun simctl launch "$UDID" com.lontras.zhidi
CONTAINER=$(xcrun simctl get_app_container "$UDID" com.lontras.zhidi data)
LAST=""
for _ in $(seq 1 55); do
  if [ -f "$CONTAINER/Documents/check-result.txt" ]; then
    STATUS=$(cat "$CONTAINER/Documents/check-result.txt")
    if [ "$STATUS" != "$LAST" ]; then echo "TEST: $STATUS"; fi
    LAST="$STATUS"
    case "$STATUS" in
      PASS*) return 0;;
      FAIL*) return 1;;
    esac
  fi
  sleep 1
done
echo 'Simulator test did not finish'
return 1
}
run_test "$PHONE" "iPhone 15"
xcrun simctl shutdown "$PHONE"
xcrun simctl boot "$PAD"
run_test "$PAD" "iPad Air M3"
