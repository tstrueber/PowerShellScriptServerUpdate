function Invoke-PowerShellZipInstall {
  param(
    [Parameter(Mandatory = $true)]
    [string]$ZipPath,
    [Parameter(Mandatory = $true)]
    [string]$DestinationPath,
    [Parameter(Mandatory = $true)]
    [string]$InstallLogPath
  )

  # The running pwsh.exe locks its own files in the target folder. The extraction is therefore done by an
  # elevated Windows PowerShell 5.1 helper process that waits until this session has ended.
  #
  # Expand-Archive is intentionally NOT used: in Windows PowerShell 5.1 a newer Microsoft.PowerShell.Archive
  # version (e.g. from the PS7 module path) may be loaded, which calls the .NET Core only overload
  # ExtractToDirectory(string, string, bool) -> "Cannot find an overload for ExtractToDirectory ... count: 3".
  # Instead the current installation is moved aside (killing locking processes if necessary), the zip is
  # extracted into an empty folder with the 2-argument overload, and the old installation is deleted afterwards.
  # If the extraction fails, the old installation is restored.
  $q = { param([string]$s) "'" + $s.Replace("'", "''") + "'" }
  $helperVariables = @"
`$parentPid       = $PID
`$zipPath         = $(& $q $ZipPath)
`$destinationPath = $(& $q ([System.IO.Path]::GetFullPath($DestinationPath).TrimEnd('\')))
`$installLogPath  = $(& $q $InstallLogPath)
"@
  $helperBody = @'
$ErrorActionPreference = 'Stop'
$maxTries = 10
$backupPath = '{0}_old_{1}' -f $destinationPath, (Get-Date -Format 'yyyyMMdd_HHmmss')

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
    catch { }  # access denied for protected/system processes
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

Start-Transcript -Path $installLogPath | Out-Null
try {
  Wait-Process -Id $parentPid -Timeout 300 -ErrorAction SilentlyContinue
  Add-Type -AssemblyName System.IO.Compression.FileSystem

  # 1. Move the current installation aside. A rename fails as long as any file inside is in use.
  $moved = $false
  if (Test-Path -LiteralPath $destinationPath) {
    $moved = Invoke-WithLockRetry -Description "moving $destinationPath to $backupPath" -LockedPath $destinationPath -Action {
      Rename-Item -LiteralPath $destinationPath -NewName (Split-Path -Path $backupPath -Leaf) -ErrorAction Stop
    }
    if (-not $moved) { throw "The current installation $destinationPath could not be moved aside (files still in use)." }
    Write-Host "Current installation moved to $backupPath"
  }

  # 2. Extract into the now empty destination folder.
  try {
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $destinationPath)
    Write-Host "Zip extracted to $destinationPath"
  }
  catch {
    Write-Host "Extraction failed, restoring the previous installation. Error: $_"
    if (Test-Path -LiteralPath $destinationPath) { Remove-Item -LiteralPath $destinationPath -Recurse -Force -ErrorAction SilentlyContinue }
    if ($moved) { Rename-Item -LiteralPath $backupPath -NewName (Split-Path -Path $destinationPath -Leaf) -ErrorAction Stop }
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

  Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
  Write-Host 'PowerShell zip extraction completed successfully.'
}
catch {
  Write-Host "PowerShell zip extraction failed. Error: $_"
  exit 1
}
finally {
  Stop-Transcript | Out-Null
}
'@
  $helperScript = $helperVariables + "`r`n" + $helperBody

  $encodedCommand = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($helperScript))
  Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
    -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-EncodedCommand', $encodedCommand) `
    -WindowStyle Hidden -ErrorAction Stop | Out-Null
}
