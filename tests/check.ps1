param([string]$dist=(Join-Path $PSScriptRoot '..\build\app'),[switch]$Relay)
$ErrorActionPreference='Stop'
Set-Location -LiteralPath (Split-Path -Parent $PSScriptRoot)
New-Item -ItemType Directory -Path .\build -Force | Out-Null
& "$dist\runtime\python.exe" -B -X utf8 tests\roundtrip.py 64
if ($LASTEXITCODE) {throw 'Protocol checks failed'}
python tests\installed.py "$dist"
if ($LASTEXITCODE) {throw 'IPC checks failed'}
if ($Relay) {
    & "$dist\runtime\python.exe" -B -X utf8 tests\relay.py
    if ($LASTEXITCODE) {throw 'Relay checks failed'}
    & "$dist\runtime\python.exe" -B -X utf8 tests\rtc.py
    if ($LASTEXITCODE) {throw 'WebRTC checks failed'}
}
& .\windows\build.ps1 -Dest $dist -Check
$env:ZHIDI_TEST_INSTALL = (Resolve-Path -LiteralPath $dist).Path
@"
import tempfile,subprocess,sys
with tempfile.TemporaryDirectory(prefix='zd-ui-') as t:
 q=subprocess.run(['build\\DesktopCheck.exe',t])
 sys.exit(q.returncode)
"@|python -
if ($LASTEXITCODE) {throw 'UI checks failed'}
