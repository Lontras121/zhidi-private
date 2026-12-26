#!/bin/bash
# This is a simulator-only overlay; the real application bundle has already been built.
set -euo pipefail
UDID=$(xcrun simctl list devices available -j | python3 -c 'import json,sys
d=json.load(sys.stdin)["devices"]
a=[(k,x["name"],x["udid"]) for k,vs in d.items() if "iOS-" in k for x in vs if x["name"].startswith("iPhone")]
print(sorted(a,key=lambda t:("iOS-18" in t[0],t[0],"Pro" in t[1]),reverse=True)[0][2])')
echo "Testing on $UDID"
xcrun simctl boot "$UDID" || true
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
xcodebuild -quiet -project Zhidi.xcodeproj -scheme Zhidi -configuration Release -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath ./Derived COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO build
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
      PASS*) exit 0;;
      FAIL*) exit 1;;
    esac
  fi
  sleep 1
done
echo 'Simulator test did not finish'
exit 1
