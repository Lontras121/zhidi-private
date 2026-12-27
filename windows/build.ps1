param(
    [string]$Dest = (Join-Path $PSScriptRoot '..\build\app'),
    [switch]$Check
)
$ErrorActionPreference = 'Stop'
$fx = "$env:windir\Microsoft.NET\Framework64\v4.0.30319"
$wpf = "$fx\WPF"
$root = Split-Path $PSScriptRoot
$build = Join-Path $root 'build'
New-Item -ItemType Directory -Path $build -Force | Out-Null
$runtime = Join-Path $Dest 'runtime'
if (!(Test-Path -LiteralPath "$runtime\python.exe")) { throw 'Run windows/prepare.py with the same destination first.' }
$source = (Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.cs').FullName
$flags = @('/nologo','/codepage:65001','/optimize+','/platform:x64','/r:System.Web.Extensions.dll',
    '/r:System.Windows.Forms.dll','/r:System.Drawing.dll','/r:System.Xaml.dll','/r:System.IO.Compression.FileSystem.dll','/r:Microsoft.CSharp.dll',
    "/r:$wpf\PresentationCore.dll","/r:$wpf\PresentationFramework.dll","/r:$wpf\WindowsBase.dll",
    "/resource:$PSScriptRoot\Home.xaml,Home.xaml","/win32icon:$PSScriptRoot\Zhidi.ico")
if ($Check) {
    $flags += @('/target:exe','/define:CHECK','/main:Zhidi.CheckEntry',"/out:$build\DesktopCheck.exe")
    $source += (Get-ChildItem -LiteralPath "$root\tests" -Filter '*.cs').FullName
} else {
    $flags += @('/target:winexe',"/out:$Dest\直递.exe")
}
& "$fx\csc.exe" @flags @source
if ($LASTEXITCODE) { throw 'Windows compilation failed' }
if (!$Check) {
    Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.py' | Where-Object Name -NotIn 'prepare.py','pack.py' |
        Copy-Item -Destination $runtime -Force
    Copy-Item -LiteralPath "$PSScriptRoot\guide.html" -Destination "$Dest\安装与使用.html" -Force
    Copy-Item -LiteralPath "$root\NOTICE.txt" -Destination "$Dest\开源组件许可.txt" -Force
}
