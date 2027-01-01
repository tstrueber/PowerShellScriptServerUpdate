function Update-GitForWindows {
  [CmdletBinding(SupportsShouldProcess)]
  param(
    [Parameter(Mandatory)][string]$DownloadPath,
    [Parameter(Mandatory)][string]$LogPath,
    [System.Net.IWebProxy]$Proxy
  )

  Write-Host ""
  Write-Host "########## Check whether a newer Git for Windows version is available" -ForegroundColor Cyan
  $result = @{ Component = 'Git'; Name = 'Git for Windows' }

  $gitExe = (Get-Command -Name "git.exe" -ErrorAction SilentlyContinue | Select-Object -First 1).Source
  if (-not $gitExe -and $env:ProgramFiles -and (Test-Path -LiteralPath "$env:ProgramFiles\Git\cmd\git.exe")) {
    $gitExe = "$env:ProgramFiles\Git\cmd\git.exe"
  }
  if (-not $gitExe) {
    Write-Host "Git is not installed on this system. Skipping Git update." -ForegroundColor Yellow
    return New-UpdateResult @result -Status Skipped -Message 'Git is not installed.'
  }

  $local = ConvertTo-GitVersion ((& $gitExe --version) -replace '^git version\s+', '').Trim()
  $remoteText = Get-GitHubVersion -Url "https://github.com/git-for-windows/git/releases/latest" -Proxy $Proxy
  $remote = ConvertTo-GitVersion $remoteText
  if (-not $remote) {
    Write-Host "Failed to retrieve a valid Git version from GitHub ('$remoteText'). Skipping update." -ForegroundColor Red
    return New-UpdateResult @result -Status Failed -Message "No valid version from GitHub ('$remoteText')."
  }
  if (-not $local) {
    Write-Host "Could not parse the local Git version. Skipping update." -ForegroundColor Red
    return New-UpdateResult @result -Status Failed -Message 'Could not parse the local Git version.'
  }

  $result.PreviousVersion = $local.Comparable
  if ($remote.Comparable -le $local.Comparable) {
    Write-Host "Latest Git version is installed ($($local.Comparable)) - no update required." -ForegroundColor Green
    return New-UpdateResult @result -Status UpToDate -Version $local.Comparable
  }

  $result.Version = $remote.Comparable
  Write-Host "Newer version found on GitHub: $remoteText (local version: $($local.Comparable))"
  if (-not $PSCmdlet.ShouldProcess("Git for Windows $($remote.FileVersion)", 'Download and install')) {
    return New-UpdateResult @result -Status WhatIf
  }

  # Git for Windows does not publish an MSI; the official installer is an Inno Setup EXE.
  $fileName = "Git-$($remote.FileVersion)-64-bit.exe"
  $installer = Join-Path -Path $DownloadPath -ChildPath $fileName
  $installLog = Join-Path -Path $LogPath -ChildPath "$(Get-Date -Format "yyyyMMdd_HHmmss")_Git-$($remote.FileVersion)-install.log"
  if (-not (Save-FileDownload -Url "https://github.com/git-for-windows/git/releases/download/v$remoteText/$fileName" -Destination $installer -Proxy $Proxy)) {
    Write-Host "Git download failed after all retries. Skipping installation." -ForegroundColor Red
    return New-UpdateResult @result -Status Failed -Message 'Download failed after all retries.'
  }

  try {
    Assert-InstallerSignature -Path $installer -Publisher 'Johannes Schindelin' # maintainer of Git for Windows
    Write-Host "Installing Git silently. Install log: $installLog"
    $arguments = @('/VERYSILENT', '/NORESTART', '/SUPPRESSMSGBOXES', '/NOCANCEL', "/LOG=`"$installLog`"")
    $process = Start-Process -FilePath $installer -ArgumentList $arguments -Wait -PassThru -ErrorAction Stop
    if ($process.ExitCode -ne 0) { throw "The installer exited with code $($process.ExitCode). See $installLog" }
    Write-Host "Git installation completed successfully." -ForegroundColor Green
    New-UpdateResult @result -Status Updated
  }
  catch {
    Write-Host "Git installation failed. Error: $PSItem" -ForegroundColor Red
    New-UpdateResult @result -Status Failed -Message "$PSItem"
  }
  finally {
    Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue
  }
}

function ConvertTo-GitVersion {
  # "2.47.1.windows.1" -> comparable 2.47.1.1, file version 2.47.1
  # "2.47.1.windows.2" -> comparable 2.47.1.2, file version 2.47.1.2
  param([string]$Text)
  if ($Text -notmatch '^(?<base>\d+\.\d+\.\d+)\.windows\.(?<rev>\d+)$') { return $null }
  $revision = [int]$Matches.rev
  [pscustomobject]@{
    Comparable  = [version]"$($Matches.base).$revision"
    FileVersion = if ($revision -gt 1) { "$($Matches.base).$revision" } else { $Matches.base }
  }
}
