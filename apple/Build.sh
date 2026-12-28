#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1
if ! command -v xcodegen > /dev/null; then brew install xcodegen; fi
python3 - <<'PY'
import zlib,struct,json,pathlib
p=pathlib.Path("Assets.xcassets/AppIcon.appiconset")
p.mkdir(parents=True,exist_ok=True)
def chunk(n,v):
 return struct.pack(">I",len(v))+n+v+struct.pack(">I",zlib.crc32(n+v))
def inside(x,y,p):
 count=0
 for (a,b),(c,d) in zip(p,p[1:]+[p[0]]):
  if (b>y)!=(d>y) and x<(c-a)*(y-b)/(d-b)+a:count+=1
 return count%2
lines=bytearray()
for y in range(1024):
 lines.append(0)
 for x in range(1024):
  lines+=bytes((250,253,255) if inside(x/8,y/8,[(22,57),(103,25),(75,105),(58,74),(90,40),(51,67)]) else (173,214,255) if inside(x/8,y/8,[(52,78),(60,88),(52,95)]) else (6,116,232))
img=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',1024,1024,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(lines))+chunk(b'IEND',b'')
(p/'AppIcon.png').write_bytes(img)
meta={'info':{'author':'xcode','version':1}}
(p.parent/'Contents.json').write_text(json.dumps(meta))
meta['images']=[{'filename':'AppIcon.png','idiom':'universal','platform':'ios','size':'1024x1024'}]
(p/'Contents.json').write_text(json.dumps(meta))
PY
xcodegen generate
xcodebuild -version
xcodebuild -project Zhidi.xcodeproj -scheme Zhidi -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath ./Derived CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO COMPILER_INDEX_STORE_ENABLE=NO build | tee xcode.log
mkdir -p Payload
cp -R Derived/Build/Products/Release-iphoneos/Zhidi.app Payload/
test -x Payload/Zhidi.app/Zhidi
test -x Payload/Zhidi.app/PlugIns/ZhidiShare.appex/ZhidiShare
plutil -lint Payload/Zhidi.app/Info.plist Payload/Zhidi.app/PlugIns/ZhidiShare.appex/Info.plist
/usr/bin/zip -q -r -y Zhidi-unsigned.ipa Payload
unzip -tq Zhidi-unsigned.ipa
ls -lh Zhidi-unsigned.ipa
shasum -a 256 Zhidi-unsigned.ipa
if [ -f Verify.sh ] && [ -f SimulatorCheck.swift ] && [ "${ZHIDI_SIMULATOR_TEST:-0}" = "1" ]; then bash Verify.sh; fi
