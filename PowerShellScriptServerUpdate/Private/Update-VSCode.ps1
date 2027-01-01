function Update-VSCode {
  [CmdletBinding(SupportsShouldProcess)]
  param(
    [Parameter(Mandatory)][string]$InstallPath,
    [Parameter(Mandatory)][string]$DownloadPath,
    [System.Net.IWebProxy]$Proxy
  )

  Write-Host ""
  Write-Host "########## Check whether a newer Visual Studio Code version is available" -ForegroundColor Cyan
  $codeExe = Join-Path -Path $InstallPath -ChildPath "Code.exe"
  if (-not (Test-Path -LiteralPath $codeExe)) {
    Write-Host "VS Code is not installed in $InstallPath. Skipping VS Code update." -ForegroundColor Yellow
    return New-UpdateResult -Component VSCode -Name 'Visual Studio Code' -Status Skipped -Message "Not installed in $InstallPath."
  }

  Update-VSCodeApplication -CodeExe $codeExe -DownloadPath $DownloadPath -Proxy $Proxy
  Update-VSCodeExtension -InstallPath $InstallPath
}

function Update-VSCodeApplication {
  [CmdletBinding(SupportsShouldProcess)]
  param([string]$CodeExe, [string]$DownloadPath, [System.Net.IWebProxy]$Proxy)

  $result = @{ Component = 'VSCode'; Name = 'Visual Studio Code' }
  $remoteText = Get-GitHubVersion -Url "https://github.com/microsoft/vscode/releases/latest" -Proxy $Proxy
  $localText = (Get-Item -LiteralPath $CodeExe).VersionInfo.ProductVersion

  [version]$remoteVersion = $null
  [version]$localVersion = $null
  if (-not [version]::TryParse([string]$remoteText, [ref]$remoteVersion)) {
    Write-Host "Failed to retrieve a valid VS Code version from GitHub ('$remoteText'). Skipping update." -ForegroundColor Red
    return New-UpdateResult @result -Status Failed -PreviousVersion $localText -Message "No valid version from GitHub ('$remoteText')."
  }
  if (-not [version]::TryParse([string]$localText, [ref]$localVersion)) {
    Write-Host "Could not parse the local VS Code version ('$localText'). Skipping update." -ForegroundColor Red
    return New-UpdateResult @result -Status Failed -Message "Could not parse the local version ('$localText')."
  }
  $result.PreviousVersion = $localText
  if ($remoteVersion -le $localVersion) {
    Write-Host "Latest VS Code version is installed ($localText) - no update required." -ForegroundColor Green
    return New-UpdateResult @result -Status UpToDate -Version $localText
  }

  $result.Version = $remoteText
  Write-Host "Newer version found on GitHub: $remoteText (local version: $localText)"
  if (-not $PSCmdlet.ShouldProcess("Visual Studio Code $remoteText", 'Close VS Code, download and install')) {
    return New-UpdateResult @result -Status WhatIf
  }

  # Download first, so VS Code is only closed when the installer is actually available.
  $installer = Join-Path -Path $DownloadPath -ChildPath "vscode_installer.exe"
  if (-not (Save-FileDownload -Url "https://code.visualstudio.com/sha/download?build=stable&os=win32-x64" -Destination $installer -Proxy $Proxy)) {
    Write-Host "VS Code download failed after all retries. Skipping installation." -ForegroundColor Red
    return New-UpdateResult @result -Status Failed -Message 'Download failed after all retries.'
  }

  try {
    Assert-InstallerSignature -Path $installer -Publisher 'Microsoft Corporation'

    Write-Host "Closing any running instances of VS Code..."
    $processes = Get-Process -Name "Code" -ErrorAction SilentlyContinue
    $processes | ForEach-Object { [void]$_.CloseMainWindow() }
    $processes | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue
    Get-Process -Name "Code" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

    Write-Host "Installing VS Code..."
    $process = Start-Process -FilePath $installer -ArgumentList '/VERYSILENT', '/NORESTART', '/MERGETASKS=!runcode' -Wait -PassThru -ErrorAction Stop
    if ($process.ExitCode -ne 0) { throw "The installer exited with code $($process.ExitCode)." }
    Write-Host "VS Code installation completed successfully." -ForegroundColor Green
    New-UpdateResult @result -Status Updated
  }
  catch {
    Write-Host "VS Code installation failed. Error: $PSItem" -ForegroundColor Red
    New-UpdateResult @result -Status Failed -Message "$PSItem"
  }
  finally {
    Remove-Item -LiteralPath $installer -Force -ErrorAction SilentlyContinue
  }
}

function Update-VSCodeExtension {
  # Extensions are per user - this updates the extensions of the account running this command.
  # The CLI is called by its full path because "code" may not be on PATH in this session yet.
  [CmdletBinding(SupportsShouldProcess)]
  param([string]$InstallPath)

  $result = @{ Component = 'VSCode'; Name = 'Extensions' }
  $cli = Join-Path -Path (Join-Path -Path $InstallPath -ChildPath "bin") -ChildPath "code.cmd"
  if (-not (Test-Path -LiteralPath $cli)) {
    Write-Host "VS Code CLI not found at $cli. Skipping extension update." -ForegroundColor Yellow
    return New-UpdateResult @result -Status Skipped -Message "VS Code CLI not found at $cli."
  }
  if (-not $PSCmdlet.ShouldProcess('VS Code extensions', 'Update')) {
    return New-UpdateResult @result -Status WhatIf
  }

  Write-Host "Starting VS Code extension update (a DeprecationWarning can be safely ignored)..."
  $before = ConvertTo-ExtensionTable (& $cli --list-extensions --show-versions)
  & $cli --update-extensions | Out-Host
  if ($LASTEXITCODE -ne 0) {
    return New-UpdateResult @result -Status Failed -Message "code --update-extensions exited with code $LASTEXITCODE."
  }
  $after = ConvertTo-ExtensionTable (& $cli --list-extensions --show-versions)

  $updated = @($after.Keys | Where-Object { $before.ContainsKey($_) -and $before[$_] -ne $after[$_] } | Sort-Object)
  foreach ($id in $updated) {
    New-UpdateResult -Component VSCode -Name $id -Status Updated -PreviousVersion $before[$id] -Version $after[$id] -Message 'VS Code extension'
  }
  if ($updated.Count -eq 0) {
    New-UpdateResult @result -Status UpToDate -Message "$($after.Count) extensions installed."
  }
}

function ConvertTo-ExtensionTable {
  # Turns lines like "ms-vscode.powershell@2025.4.0" into a table of id and version.
  param([string[]]$Line)
  $table = @{}
  foreach ($entry in $Line) {
    if ($entry -match '^(?<id>[\w-]+\.[\w.-]+)@(?<version>\S+)$') { $table[$Matches.id] = $Matches.version }
  }
  return $table
}
