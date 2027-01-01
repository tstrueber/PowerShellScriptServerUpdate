function Invoke-PowerShellZipInstall {
  # Starts Scripts/Install-PowerShellZip.ps1 in a separate Windows PowerShell 5.1 process. It waits for this session to end.
  param(
    [Parameter(Mandatory)][string]$ZipPath,
    [Parameter(Mandatory)][string]$ExpectedHash,
    [Parameter(Mandatory)][string]$DestinationPath,
    [Parameter(Mandatory)][string]$InstallLogPath
  )
  $script = Join-Path -Path (Split-Path -Parent $PSScriptRoot) -ChildPath 'Scripts' -AdditionalChildPath 'Install-PowerShellZip.ps1'
  # Start-Process joins the arguments without quoting them, so paths are quoted here.
  $arguments = @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden'
    '-File', "`"$script`""
    '-ParentProcessId', $PID
    '-ZipPath', "`"$ZipPath`""
    '-ExpectedHash', $ExpectedHash
    '-DestinationPath', "`"$($DestinationPath.TrimEnd('\'))`""
    '-InstallLogPath', "`"$InstallLogPath`""
  )
  Start-Process -FilePath "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $arguments -WindowStyle Hidden -ErrorAction Stop | Out-Null
}
