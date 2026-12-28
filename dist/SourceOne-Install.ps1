#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess = $true)]
param(
  [string]$InstallerPath,
  [string]$ExpectedSha256 = '__SHA256__',
  [string]$InstalledPath,
  [string]$LogDir = (Join-Path $env:ProgramData 'SourceOne\logs'),
  [int]$TimeoutSec = 1800,
  [int]$MinFreeMB = 500,
  [switch]$RequireSignature
)
$ErrorActionPreference = 'Stop'
$EmbeddedB64 = '__B64__'
$script:Tmp = $null
New-Item -ItemType Directory -Force -Path $LogDir -WhatIf:$false | Out-Null
$Log = Join-Path $LogDir 'SourceOne_Install.log'
function Log([string]$m) {
  $l = '{0} {1}' -f (Get-Date -Format 's'), $m
  Write-Host $l
  Add-Content -Path $Log -Value $l -WhatIf:$false
}
function Quit([int]$c, [string]$m) { Log "exit=$c $m"; exit $c }
$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$admin = ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
try {
  if (-not $WhatIfPreference -and -not $admin) { Quit 10 'Run from an elevated session.' }
  if ($InstallerPath) {
    $exe = $InstallerPath
  } elseif ($EmbeddedB64 -and $EmbeddedB64 -ne '__B64__') {
    $script:Tmp = Join-Path $env:TEMP 'SourceOne_pkgInstaller.exe'
    [IO.File]::WriteAllBytes($script:Tmp, [Convert]::FromBase64String($EmbeddedB64))
    $exe = $script:Tmp
  } else {
    Quit 11 'No installer: pass -InstallerPath or build with an embedded installer.'
  }
  if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { Quit 11 "Installer not found: $exe" }
  $fs = [IO.File]::OpenRead($PSCmdlet.GetUnresolvedProviderPathFromPSPath($exe)); try { $hash = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($fs))).Replace('-','') } finally { $fs.Dispose() }
  Log "sha256=$hash"
  if (-not $ExpectedSha256 -or $ExpectedSha256 -eq '__SHA256__') { Quit 18 'No expected SHA-256 supplied; refusing to install unverified.' }
    if ($hash -ne $ExpectedSha256) { Quit 12 'SHA-256 mismatch.' }
  if ($RequireSignature) {
    $sig = Get-AuthenticodeSignature -LiteralPath $exe
    if ($sig.Status -ne 'Valid') { Quit 13 "Signature status: $($sig.Status)" }
  }
  $drive = $env:SystemDrive.TrimEnd(':')
  $freeMB = [math]::Round((Get-PSDrive -Name $drive).Free / 1MB)
  if ($freeMB -lt $MinFreeMB) { Quit 14 "Only ${freeMB}MB free; need ${MinFreeMB}MB." }
  if (-not $PSCmdlet.ShouldProcess($exe, 'Silent install')) { Quit 0 'WhatIf: checks passed, installer not run.' }
  $instLog = Join-Path $LogDir 'pkgInstaller_Install.log'
  $argList = @('/SP-', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$instLog`"")
  $p = Start-Process -FilePath $exe -ArgumentList $argList -PassThru
  if (-not $p.WaitForExit($TimeoutSec * 1000)) { $p.Kill(); Quit 16 "Timed out after ${TimeoutSec}s." }
  $rc = $p.ExitCode
  if ($rc -ne 0) { Quit $rc "Installer returned $rc" }
  if ($InstalledPath -and -not (Test-Path -LiteralPath $InstalledPath)) { Quit 15 "Install path missing: $InstalledPath" }
  Quit 0 'Install OK'
}
catch { Quit 17 "Unexpected error: $_" }
finally {
  if ($script:Tmp -and (Test-Path $script:Tmp)) { Remove-Item $script:Tmp -Force -WhatIf:$false }
}
