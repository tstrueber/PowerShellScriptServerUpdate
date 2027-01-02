function Update-PowerShellCore {
  [CmdletBinding(SupportsShouldProcess)]
  param(
    [Parameter(Mandatory)][string]$DownloadPath,
    [Parameter(Mandatory)][string]$LogPath,
    [switch]$UseZip,
    [System.Net.WebProxy]$Proxy
  )

  Write-Host ""
  Write-Host "############ Check whether a newer PowerShell version is available..." -ForegroundColor Cyan
  # Prefer winget when available, unless the ZIP method was explicitly requested.
  $winget = if ($UseZip) { $null } else { Get-Command -Name "winget.exe" -ErrorAction SilentlyContinue | Select-Object -First 1 }
  if ($winget) {
    return Update-PowerShellWithWinget -WingetPath $winget.Source -Proxy $Proxy
  }
  if (-not $UseZip) {
    Write-Host "winget is not available. Falling back to the ZIP based PowerShell update." -ForegroundColor Yellow
  }
  Update-PowerShellWithZip -DownloadPath $DownloadPath -LogPath $LogPath -Proxy $Proxy
}

function Invoke-Winget {
  # Runs winget and returns its output and exit code. Separate function so that tests can replace it.
  param([string]$Path, [string[]]$Arguments)
  Write-Host "Running: winget $($Arguments -join ' ')"
  $output = & $Path @Arguments 2>&1 | Out-String
  if (-not [string]::IsNullOrWhiteSpace($output)) { Write-Host $output.Trim() }
  [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = $output }
}

function Update-PowerShellWithWinget {
  [CmdletBinding(SupportsShouldProcess)]
  param([string]$WingetPath, [System.Net.WebProxy]$Proxy)

  $result = @{ Component = 'PowerShell'; Name = 'PowerShell 7'; PreviousVersion = [string]$PSVersionTable.PSVersion }
  # 0x8A150014 APPINSTALLER_CLI_ERROR_NO_APPLICATIONS_FOUND
  $noPackageFound = -1978335212

  # --exact avoids matching Microsoft.PowerShell.Preview; the agreement switches prevent interactive prompts.
  $common = @('--id', 'Microsoft.PowerShell', '--exact', '--source', 'winget', '--accept-source-agreements', '--disable-interactivity')

  # winget only accepts --proxy when the admin setting ProxyCommandLineOptions is enabled (requires admin rights).
  if ($Proxy -and $PSCmdlet.ShouldProcess('winget setting ProxyCommandLineOptions', 'Enable')) {
    $setting = Invoke-Winget -Path $WingetPath -Arguments @('settings', '--enable', 'ProxyCommandLineOptions')
    if ($setting.ExitCode -eq 0) {
      $common += @('--proxy', $Proxy.Address.AbsoluteUri.TrimEnd('/'))
    }
    else {
      Write-Host "Could not enable the winget admin setting ProxyCommandLineOptions (exit code $($setting.ExitCode)). winget uses the system proxy settings." -ForegroundColor Yellow
    }
  }

  try {
    $available = Invoke-Winget -Path $WingetPath -Arguments (@('list') + $common + '--upgrade-available')
    $hasUpgrade = $available.ExitCode -eq 0 -and $available.Output -match 'Microsoft\.PowerShell'

    if (-not $hasUpgrade) {
      if ($available.ExitCode -notin 0, $noPackageFound) {
        throw "The winget check failed with exit code $($available.ExitCode)."
      }
      # "Nothing found" means either "no upgrade" or "winget does not know this installation". Only the first is fine.
      $installed = Invoke-Winget -Path $WingetPath -Arguments (@('list') + $common)
      if ($installed.ExitCode -ne 0 -or $installed.Output -notmatch 'Microsoft\.PowerShell') {
        throw "winget does not manage this PowerShell installation (exit code $($installed.ExitCode)), so it cannot tell whether an update exists. Use -UsePowerShellZip for ZIP installations."
      }
      Write-Host "No newer PowerShell version found via winget." -ForegroundColor Green
      return New-UpdateResult @result -Status UpToDate -Version $PSVersionTable.PSVersion
    }

    # The table row reads: name, id, installed version, available version, source
    if ($available.Output -match 'Microsoft\.PowerShell\s+(?:<\s*)?\d\S*\s+(?<new>\d+(\.\d+){1,3})') {
      $result.Version = $Matches.new -replace '^(\d+\.\d+\.\d+)\.0$', '$1'
    }
    if (-not $PSCmdlet.ShouldProcess('PowerShell 7', 'Upgrade with winget')) {
      return New-UpdateResult @result -Status WhatIf
    }
    $upgrade = Invoke-Winget -Path $WingetPath -Arguments (@('upgrade') + $common + @('--silent', '--accept-package-agreements'))
    if ($upgrade.ExitCode -ne 0) { throw "winget upgrade failed with exit code $($upgrade.ExitCode)." }
    Write-Host "PowerShell upgrade via winget completed. Restart the PowerShell session to use the new version." -ForegroundColor Green
    New-UpdateResult @result -Status Updated -Message 'Restart PowerShell to use the new version.'
  }
  catch {
    Write-Host "PowerShell update via winget failed. Error: $PSItem" -ForegroundColor Red
    New-UpdateResult @result -Status Failed -Message "$PSItem"
  }
}

function Update-PowerShellWithZip {
  [CmdletBinding(SupportsShouldProcess)]
  param([string]$DownloadPath, [string]$LogPath, [System.Net.IWebProxy]$Proxy)

  # Compare Major.Minor.Patch only - [version] cannot parse preview suffixes like "7.6.0-preview.1".
  $localVersion = [version]::new($PSVersionTable.PSVersion.Major, $PSVersionTable.PSVersion.Minor, $PSVersionTable.PSVersion.Patch)
  $result = @{ Component = 'PowerShell'; Name = 'PowerShell 7'; PreviousVersion = [string]$localVersion }

  $remoteText = Get-GitHubVersion -Url "https://github.com/PowerShell/PowerShell/releases/latest" -Proxy $Proxy
  [version]$remoteVersion = $null
  if (-not [version]::TryParse([string]$remoteText, [ref]$remoteVersion)) {
    Write-Host "Failed to retrieve a valid PowerShell version from GitHub ('$remoteText'). Skipping update." -ForegroundColor Red
    return New-UpdateResult @result -Status Failed -Message "No valid version from GitHub ('$remoteText')."
  }
  if ($remoteVersion -le $localVersion) {
    Write-Host "Latest PowerShell version is installed ($localVersion) - no update required." -ForegroundColor Green
    return New-UpdateResult @result -Status UpToDate -Version $localVersion
  }

  $result.Version = $remoteText
  $targetPath = "$env:ProgramFiles\PowerShell\7"
  if (-not (Test-Path -LiteralPath (Join-Path -Path $targetPath -ChildPath 'pwsh.exe'))) {
    Write-Host "PowerShell is not installed in $targetPath. Skipping the ZIP update." -ForegroundColor Yellow
    return New-UpdateResult @result -Status Skipped -Message "Not installed in $targetPath."
  }
  Write-Host "Newer version found on GitHub: $remoteText (local version: $localVersion). Target folder: $targetPath"
  if (-not $PSCmdlet.ShouldProcess($targetPath, "Replace with PowerShell $remoteText from ZIP")) {
    return New-UpdateResult @result -Status WhatIf
  }

  $fileName = "PowerShell-$remoteText-win-x64.zip"
  $zipPath = Join-Path -Path $DownloadPath -ChildPath $fileName
  $installLog = Join-Path -Path $LogPath -ChildPath "$(Get-Date -Format "yyyyMMdd_HHmmss")_PowerShell-$remoteText-zip-install.log"
  $hashListPath = Join-Path -Path $DownloadPath -ChildPath "PowerShell-$remoteText-hashes.sha256"
  $releaseUrl = "https://github.com/PowerShell/PowerShell/releases/download/v$remoteText"
  if (-not (Save-FileDownload -Url "$releaseUrl/hashes.sha256" -Destination $hashListPath -Proxy $Proxy) -or
    -not (Save-FileDownload -Url "$releaseUrl/$fileName" -Destination $zipPath -Proxy $Proxy)) {
    Write-Host "PowerShell ZIP download failed after all retries. Skipping installation." -ForegroundColor Red
    return New-UpdateResult @result -Status Failed -Message 'Download failed after all retries.'
  }

  try {
    $expectedHash = Get-PublishedHash -HashListPath $hashListPath -FileName $fileName
    Assert-FileHash -Path $zipPath -ExpectedHash $expectedHash
    Unblock-File -Path $zipPath -ErrorAction Stop
    Invoke-PowerShellZipInstall -ZipPath $zipPath -ExpectedHash $expectedHash -DestinationPath $targetPath -InstallLogPath $installLog
    Write-Host "PowerShell ZIP extraction was started in the background. Close this session to let it finish. Log: $installLog" -ForegroundColor Green
    New-UpdateResult @result -Status Started -Message "Close this session to let the update finish. Log: $installLog"
  }
  catch {
    Write-Host "Failed to start the PowerShell ZIP extraction. Error: $PSItem" -ForegroundColor Red
    Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
    New-UpdateResult @result -Status Failed -Message "$PSItem"
  }
  finally {
    Remove-Item -LiteralPath $hashListPath -Force -ErrorAction SilentlyContinue
  }
}
