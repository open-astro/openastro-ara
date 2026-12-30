<#
Make the Windows installer of the app (#2398) from a release bundle, with the version of the
VERSION file. It is for the kind of computer that the bundle is for: x64 or ARM64.

  packaging\client\windows\build.ps1 <release bundle> <output folder>

ci.yml calls this on each client pull request, tries the installer (try.ps1) and throws it
away. It needs Python, Visual Studio with C++ and Inno Setup 6
(winget install JRSoftware.InnoSetup). It gets the small WebView2 installer from Microsoft.

To sign: set ARA_SIGN_COMMAND to the command that signs one file, with $f for the file and $q
for a quote (https://jrsoftware.org/ishelp/topic_setup_signtool.htm). Without it, nothing is
signed. Nothing else has to change.
#>
param(
  [Parameter(Mandatory)] [string] $Bundle,
  [Parameter(Mandatory)] [string] $Out
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot\..\..\..").Path
$bundles = @(Resolve-Path $Bundle)
if ($bundles.Count -ne 1) { throw "$Bundle is $($bundles.Count) folders: name one" }
$bundlePath = $bundles[0].Path
$outPath = (New-Item -ItemType Directory -Force $Out).FullName

# The kind of computer, from the header of the program.
$bytes = [IO.File]::ReadAllBytes("$bundlePath\openastroara.exe")
$machine = [BitConverter]::ToUInt16($bytes, [BitConverter]::ToInt32($bytes, 0x3C) + 4)
$arch = switch ($machine) {
  0x8664 { 'x64' }
  0xAA64 { 'arm64' }
  default { throw ('no Windows app for machine 0x{0:X}' -f $machine) }
}

$version = & python "$root\scripts\version.py" --semver
if ($LASTEXITCODE) { throw 'scripts/version.py failed' }

# The Visual C++ runtime. Microsoft allows its files next to the program, and that needs no admin.
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$studio = & $vswhere -latest -products * -property installationPath
$runtime = Get-Item "$studio\VC\Redist\MSVC\*\$arch\Microsoft.VC*.CRT" |
  Sort-Object { (Get-Item "$($_.FullName)\vcruntime140.dll").VersionInfo.FileVersionRaw } | Select-Object -Last 1
if (-not $runtime) { throw "Visual Studio has no $arch C++ runtime" }

$iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") |
  Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 is not installed: winget install JRSoftware.InnoSetup' }

$work = (New-Item -ItemType Directory (Join-Path ([IO.Path]::GetTempPath()) "ara-installer-$([Guid]::NewGuid())")).FullName
try {
  # Microsoft changes this file in place, so its signature is checked and not a checksum.
  $webview2 = "$work\webview2.exe"
  Invoke-WebRequest 'https://go.microsoft.com/fwlink/p/?LinkId=2124703' -OutFile $webview2 -UseBasicParsing
  $signature = Get-AuthenticodeSignature $webview2
  if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch '(^|, )O=Microsoft Corporation(,|$)') {
    throw "the WebView2 installer is not signed by Microsoft: $($signature.Status)"
  }

  $arguments = @('/Qp', "/DBundle=$bundlePath", "/DRuntime=$($runtime.FullName)", "/DWebView2=$webview2", "/DOut=$outPath", "/DVersion=$version", "/DArch=$arch")
  if ($env:ARA_SIGN_COMMAND) { $arguments += '/DSign', "/Sara=$env:ARA_SIGN_COMMAND" }
  & $iscc @arguments "$PSScriptRoot\openastroara.iss"
  if ($LASTEXITCODE) { throw 'Inno Setup failed' }
} finally {
  Remove-Item -Recurse -Force $work
}
Get-FileHash "$outPath\openastroara-client-$version-windows-$arch-setup.exe" | Format-List Hash, Path
