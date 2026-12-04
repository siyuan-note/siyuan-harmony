# SiYuan HarmonyOS - build + install + launch on device
# Usage:
#   powershell -ExecutionPolicy Bypass -File run-on-device.ps1 -Device 192.168.3.13:41209
#   powershell -ExecutionPolicy Bypass -File run-on-device.ps1 -SkipBuild
param(
  [string]$Device = "",
  [string]$Bundle = "org.b3log.siyuan.ho",
  [string]$Ability = "EntryAbility",
  [switch]$SkipBuild,
  [switch]$Log
)

$ErrorActionPreference = 'Stop'

$dev  = 'D:\DevEco Studio'
$proj = 'D:\DevEcoStudioProjects\siyuan-harmony'
$hdc  = "$dev\sdk\default\openharmony\toolchains\hdc.exe"

$env:DEVECO_SDK_HOME    = "$dev\sdk"
$env:JAVA_HOME          = "$dev\jbr"
$env:DEVECO_STUDIO_HOME = $dev
$env:PATH = "$dev\jbr\bin;$dev\tools\node;$dev\tools\ohpm\bin;$dev\sdk\default\openharmony\toolchains;$env:PATH"

function Step($m) { Write-Host "==> $m" -ForegroundColor Cyan }

if ($Device -ne "") {
  Step "connect wireless device $Device"
  & $hdc tconn $Device
}

$targets = & $hdc list targets 2>$null | Where-Object { $_ -and $_ -notmatch 'Empty' }
if (-not $targets) { Write-Host "NO DEVICE: use -Device IP:PORT or enable USB debugging" -ForegroundColor Red; exit 1 }
Write-Host ("device: " + ($targets -join ', ')) -ForegroundColor Green

if (-not $SkipBuild) {
  Step "build hap"
  Set-Location $proj
  & "$dev\tools\hvigor\bin\hvigorw.bat" --mode module -p product=default -p buildMode=debug assembleHap --no-daemon
}

$outDir = Join-Path $proj 'entry\build\default\outputs\default'
$signed = Get-ChildItem $outDir -Filter '*-signed.hap' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($signed) { $hap = $signed.FullName }
else {
  $any = Get-ChildItem $outDir -Filter '*.hap' -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $any) { Write-Host "NO HAP in $outDir" -ForegroundColor Red; exit 1 }
  $hap = $any.FullName
  Write-Host "WARN: unsigned hap, install will fail. configure signing first." -ForegroundColor Yellow
}
Write-Host "hap: $hap" -ForegroundColor Green

Step "install"
& $hdc install -r $hap
if ($LASTEXITCODE -ne 0) { Write-Host "INSTALL FAILED exit=$LASTEXITCODE" -ForegroundColor Red; exit $LASTEXITCODE }

Step "launch $Bundle / $Ability"
& $hdc shell aa start -a $Ability -b $Bundle

if ($Log) {
  Step "hilog follow (Ctrl+C to stop)"
  & $hdc shell hilog | Select-String -Pattern "siyuan|b3log|kernel|GoLog"
}
