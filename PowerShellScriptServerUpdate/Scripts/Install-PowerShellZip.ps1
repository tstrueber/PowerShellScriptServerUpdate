<#
.SYNOPSIS
Replaces an installed PowerShell 7 with the contents of a PowerShell ZIP package.

.DESCRIPTION
Update-ScriptServer starts this script in an elevated Windows PowerShell 5.1 process, because a running pwsh.exe
locks its own files. The script waits until the calling session has ended, then:

1. checks the SHA256 hash of the ZIP,
2. moves the current installation aside and stops processes that still lock it,
3. extracts the ZIP and carries over all-users profiles and powershell.config.json,
4. deletes the previous installation, or restores it if step 3 failed.

This script must stay compatible with Windows PowerShell 5.1 and contain only ASCII characters.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)][int]$ParentProcessId,
  [Parameter(Mandatory = $true)][string]$ZipPath,
  [Parameter(Mandatory = $true)][string]$ExpectedHash,
  [Parameter(Mandatory = $true)][string]$DestinationPath,
  [Parameter(Mandatory = $true)][string]$InstallLogPath
)

$ErrorActionPreference = 'Stop'
$maxTries = 10
$backupPath = '{0}_old_{1}' -f $DestinationPath, (Get-Date -Format 'yyyyMMdd_HHmmss')

function Stop-LockingProcess {
  param([string]$Path)
  $root = $Path.TrimEnd('\') + '\'
  foreach ($proc in (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne $PID })) {
    $isLocking = $false
    try {
      if ($proc.Path -and $proc.Path.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
        $isLocking = $true
      }
      else {
        foreach ($module in $proc.Modules) {
          if ($module.FileName -and $module.FileName.StartsWith($root, [System.StringComparison]::OrdinalIgnoreCase)) {
            $isLocking = $true
            break
          }
        }
      }
    }
    catch { $isLocking = $false }  # access denied for protected/system processes
    if ($isLocking) {
      Write-Host ('Stopping process {0} (PID {1}) which locks files in {2}' -f $proc.ProcessName, $proc.Id, $Path)
      Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    }
  }
}

function Invoke-WithLockRetry {
  param([string]$Description, [string]$LockedPath, [scriptblock]$Action)
  for ($i = 1; $i -le $maxTries; $i++) {
    try {
      & $Action
      return $true
    }
    catch {
      Write-Host ('Attempt {0}/{1}: {2} failed. Error: {3}' -f $i, $maxTries, $Description, $_)
      if ($i -lt $maxTries) {
        Stop-LockingProcess -Path $LockedPath
        Start-Sleep -Seconds 3
      }
    }
  }
  return $false
}

function Copy-MachineSetting {
  # Carries the machine-wide settings in $PSHOME over to the new installation: all-users profiles of every host
  # and powershell.config.json, which holds the machine-wide execution policy.
  param([string]$From, [string]$To)
  Get-ChildItem -LiteralPath $From -File | Where-Object { $_.Name -eq 'profile.ps1' -or $_.Name -like '*_profile.ps1' } | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $To -Force -ErrorAction Stop
    Write-Host "Profile carried over: $($_.Name)"
  }

  $oldConfig = Join-Path $From 'powershell.config.json'
  $newConfig = Join-Path $To 'powershell.config.json'
  if (-not (Test-Path -LiteralPath $oldConfig)) { return }
  if (Test-Path -LiteralPath $newConfig) {
    # Existing settings win, settings that only the new version has are kept.
    try {
      $merged = [System.IO.File]::ReadAllText($newConfig) | ConvertFrom-Json
      $existing = [System.IO.File]::ReadAllText($oldConfig) | ConvertFrom-Json
      foreach ($property in $existing.PSObject.Properties) {
        $merged | Add-Member -MemberType NoteProperty -Name $property.Name -Value $property.Value -Force
      }
      [System.IO.File]::WriteAllText($newConfig, ($merged | ConvertTo-Json -Depth 20))
      Write-Host 'powershell.config.json carried over and merged.'
      return
    }
    catch { Write-Host "powershell.config.json could not be merged, keeping the existing file. Error: $_" }
  }
  Copy-Item -LiteralPath $oldConfig -Destination $newConfig -Force -ErrorAction Stop
  Write-Host 'powershell.config.json carried over.'
}

Start-Transcript -Path $InstallLogPath | Out-Null
try {
  Wait-Process -Id $ParentProcessId -Timeout 300 -ErrorAction SilentlyContinue
  Add-Type -AssemblyName System.IO.Compression.FileSystem

  # The file was checked after the download. Check it again, because time has passed since then.
  if ((Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash -ne $ExpectedHash) {
    throw "The SHA256 hash of $ZipPath does not match the published hash."
  }

  # 1. Move the current installation aside. A rename fails as long as any file inside is in use.
  $moved = $false
  if (Test-Path -LiteralPath $DestinationPath) {
    $moved = Invoke-WithLockRetry -Description "moving $DestinationPath to $backupPath" -LockedPath $DestinationPath -Action {
      Rename-Item -LiteralPath $DestinationPath -NewName (Split-Path -Path $backupPath -Leaf) -ErrorAction Stop
    }
    if (-not $moved) { throw "The current installation $DestinationPath could not be moved aside (files still in use)." }
    Write-Host "Current installation moved to $backupPath"
  }

  # 2. Extract into the now empty destination folder.
  # Expand-Archive is intentionally NOT used: in Windows PowerShell 5.1 a newer Microsoft.PowerShell.Archive version
  # (e.g. from the PS7 module path) may be loaded, which calls the .NET Core only overload
  # ExtractToDirectory(string, string, bool) -> "Cannot find an overload for ExtractToDirectory ... count: 3".
  try {
    [System.IO.Compression.ZipFile]::ExtractToDirectory($ZipPath, $DestinationPath)
    Write-Host "Zip extracted to $DestinationPath"
    if ($moved) { Copy-MachineSetting -From $backupPath -To $DestinationPath }
  }
  catch {
    Write-Host "Installation failed, restoring the previous installation. Error: $_"
    if (Test-Path -LiteralPath $DestinationPath) { Remove-Item -LiteralPath $DestinationPath -Recurse -Force -ErrorAction SilentlyContinue }
    if ($moved) { Rename-Item -LiteralPath $backupPath -NewName (Split-Path -Path $DestinationPath -Leaf) -ErrorAction Stop }
    throw
  }

  # 3. Delete the previous installation.
  if ($moved) {
    $deleted = Invoke-WithLockRetry -Description "deleting $backupPath" -LockedPath $backupPath -Action {
      Remove-Item -LiteralPath $backupPath -Recurse -Force -ErrorAction Stop
    }
    if ($deleted) { Write-Host "Previous installation $backupPath deleted." }
    else { Write-Host "WARNING: previous installation $backupPath could not be deleted completely - please remove it manually." }
  }

  Remove-Item -LiteralPath $ZipPath -Force -ErrorAction SilentlyContinue
  Write-Host 'PowerShell zip extraction completed successfully.'
}
catch {
  Write-Host "PowerShell zip extraction failed. Error: $_"
  Remove-Item -LiteralPath $ZipPath -Force -ErrorAction SilentlyContinue
  exit 1
}
finally {
  Stop-Transcript | Out-Null
}
