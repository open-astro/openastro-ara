<#
Try the installer of the app (#2398): install it, install it again over an older version, start
the app, see that it stays up, and uninstall it. For CI: it first removes WebView2 from the computer, where Windows allows that.

  packaging\client\windows\try.ps1 <folder with the installer>
#>
param([Parameter(Mandatory)] [string] $Folder)
$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'only for CI: this removes WebView2 from the computer' }

function Check([bool] $Right, [string] $What) {
  if (-not $Right) { throw "not right: $What" }
  Write-Host "ok: $What"
}
function Run([string] $File, [string[]] $Arguments) {
  $run = Start-Process $File $Arguments -PassThru
  if (-not $run.WaitForExit(300000)) { $run.Kill(); throw "$File did not end in 5 minutes" }
  $run.ExitCode
}

$client = 'Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
$keys = "HKLM:\SOFTWARE\WOW6432Node\$client", "HKCU:\Software\$client"
function WebView2 { $keys | Where-Object { (Get-ItemProperty $_ -ErrorAction SilentlyContinue).pv } }

# A computer without WebView2, as some with Windows 10 are.
Get-Item "${env:ProgramFiles(x86)}\Microsoft\EdgeWebView\Application\*\Installer\setup.exe" -ErrorAction SilentlyContinue |
  ForEach-Object { Run $_.FullName '--uninstall', '--msedgewebview', '--system-level', '--force-uninstall' | Out-Null }
# Windows 11 has WebView2 as a part of itself and does not let it go. Windows Server does.
if ((Get-CimInstance Win32_OperatingSystem).ProductType -eq 1) {
  Write-Host 'not tried: WebView2 is a part of this Windows, so the installer has nothing to bring'
} else {
  Check (-not (WebView2)) 'WebView2 is gone before the installation'
}

$setup = @(Get-Item "$Folder\openastroara-client-*-setup.exe")
Check ($setup.Count -eq 1) 'there is one installer'
$log = "$env:RUNNER_TEMP\ara-setup.log"
function Install([string] $What) {
  $code = Run $setup[0].FullName '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$log`""
  if ($code) { Get-Content $log }
  Check ($code -eq 0) $What
}
Install 'the installer ends well'

$app = "$env:LOCALAPPDATA\Programs\OpenAstro Ara"
$exe = "$app\openastroara.exe"
$link = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\OpenAstro Ara.lnk"
Check (Test-Path $exe) 'the app is in the folder of the person'
Check (Test-Path $link) 'the Start menu has the app'
Check ([bool](WebView2)) 'WebView2 is there after the installation'

# An older version can have files that this one no longer has.
$old = "$app\old.dll", "$app\data\old.txt"
$old | ForEach-Object { Set-Content $_ 'from an older version' }
Install 'the installer ends well over an older version'
Check (-not ($old | Where-Object { Test-Path $_ })) 'the files of the older version are gone'
Check (Test-Path $exe) 'the app is there after the update'

$run = Start-Process $link -PassThru
Start-Sleep 30
$run = Get-Process openastroara -ErrorAction SilentlyContinue
Check ($run -and -not $run.HasExited) 'the app stays up'
Check ($run.MainWindowTitle -like 'OpenAstro Ara*') "the app has its window: '$($run.MainWindowTitle)'"
# The computer that builds has the Visual C++ runtime too, so look at which one the app took.
$runtime = @($run.Modules | Where-Object ModuleName -match '^(msvcp|vcruntime|concrt)140')
Check ($runtime.Count -gt 0) 'the app uses the Visual C++ runtime'
$runtime | ForEach-Object { Check ($_.FileName -like "$app\*") "$($_.ModuleName) is the one that came with the app" }

# Where Windows keeps the settings: the names come from the program itself (Runner.rc).
$names = (Get-Item $exe).VersionInfo
$settings = "$env:APPDATA\$($names.CompanyName)\$($names.ProductName)"
Check (Test-Path $settings) "the app keeps its settings in $settings"
Set-Content "$settings\kept.txt" 'the settings of the person'
$run.Kill()
$run.WaitForExit()

Check ((Run "$app\unins000.exe" '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') -eq 0) 'the uninstaller ends well'
# The uninstaller goes on in a copy of itself.
foreach ($i in 1..60) { if (-not (Test-Path $app)) { break }; Start-Sleep 1 }
Check (-not (Test-Path $app)) 'the app is gone'
Check (-not (Test-Path $link)) 'the Start menu entry is gone'
Check (Test-Path "$settings\kept.txt") 'the settings stay'
