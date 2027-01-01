function Update-ScriptServer {
  <#
  .SYNOPSIS
  Updates PowerShell 7, PowerShell Gallery modules, VS Code and Git for Windows on an admin workstation or script server.

  .DESCRIPTION
  Runs all four updates, or only those named with -Component. Needs an elevated PowerShell 7 session on Windows.
  VS Code and Git are only updated when they are already installed. VS Code is closed during its update.

  Modules are saved for all users. Older versions of the processed modules are deleted from -ModulePath.
  The command returns one object per processed item and writes a transcript to -LogPath.

  .PARAMETER Component
  What to update: Modules, VSCode, Git, PowerShell. Default: all of them.

  .PARAMETER ModuleName
  The PowerShell Gallery modules to install and keep current. Modules that are missing are installed.

  .PARAMETER BlockedVersion
  Module versions that must not be installed, as a hashtable of module name and versions. Use "*" as the name to
  block a version for all modules. Blocked versions that are already installed are removed.

  .PARAMETER UsePowerShellZip
  Updates PowerShell from the ZIP package on GitHub instead of winget. The installation folder is replaced after
  this session has been closed. All-users profiles and the machine-wide configuration are kept.

  .PARAMETER ProxyUri
  Proxy for all downloads, for example http://proxy.example.com:8080. The Windows credentials of the current
  account are used. Without this parameter, the system settings apply.

  .PARAMETER ModulePath
  The folder in which the modules are managed.

  .PARAMETER VSCodePath
  The folder of the system-wide VS Code installation.

  .PARAMETER LogPath
  The folder for transcripts and installer logs.

  .PARAMETER DownloadPath
  The folder for downloaded installers. Use a folder that only administrators can write to, like the default below
  Program Files, so that nobody can swap an installer before it runs. Modules are buffered in the temp directory.

  .EXAMPLE
  Update-ScriptServer

  Updates everything with the default module list.

  .EXAMPLE
  Update-ScriptServer -Component Modules -ModuleName ExchangeOnlineManagement, MicrosoftTeams

  Updates only the two named modules.

  .EXAMPLE
  Update-ScriptServer -WhatIf

  Shows what would be updated without changing anything.

  .EXAMPLE
  Update-ScriptServer | Where-Object Status -eq Failed

  Shows only the updates that failed.

  .OUTPUTS
  PowerShellScriptServerUpdate.Result
  #>
  [CmdletBinding(SupportsShouldProcess)]
  [OutputType('PowerShellScriptServerUpdate.Result')]
  param(
    [Parameter(Position = 0)]
    [ValidateSet('Modules', 'VSCode', 'Git', 'PowerShell')]
    [string[]]$Component = @('Modules', 'VSCode', 'Git', 'PowerShell'),

    [ValidateNotNullOrEmpty()]
    [string[]]$ModuleName = @(
      'PackageManagement', 'AIPService', 'MicrosoftTeams', 'Microsoft.Graph', 'Microsoft.Graph.Beta',
      'ExchangeOnlineManagement', 'Microsoft.Online.Sharepoint.PowerShell', 'ORCA', 'Pnp.PowerShell',
      'MSCommerce', 'MSAL.PS', 'WhiteboardAdmin', 'ImportExcel'
    ),

    [hashtable]$BlockedVersion = @{ 'ExchangeOnlineManagement' = @('3.10.0') },

    [switch]$UsePowerShellZip,

    [string]$ProxyUri,

    [ValidateNotNullOrEmpty()]
    [string]$ModulePath = "$env:ProgramFiles\PowerShell\Modules",

    [ValidateNotNullOrEmpty()]
    [string]$VSCodePath = "$env:ProgramFiles\Microsoft VS Code",

    [ValidateNotNullOrEmpty()]
    [string]$LogPath = "$env:ProgramData\PowerShellScriptServerUpdate\Logs",

    [ValidateNotNullOrEmpty()]
    [string]$DownloadPath = "$env:ProgramFiles\PowerShellScriptServerUpdate\Downloads"
  )

  Assert-UpdateEnvironment

  # Logs and the temporary folder are also needed for -WhatIf.
  foreach ($folder in $LogPath, $DownloadPath) {
    if (-not (Test-Path -LiteralPath $folder)) {
      New-Item -Path $folder -ItemType Directory -Force -WhatIf:$false -Confirm:$false -ErrorAction Stop | Out-Null
    }
  }
  $transcript = Join-Path -Path $LogPath -ChildPath "$(Get-Date -Format 'yyyyMMdd_HHmmss')_Update-ScriptServer.log"
  Start-Transcript -Path $transcript -WhatIf:$false -Confirm:$false | Out-Null

  $proxy = $null
  $proxyState = $null
  try {
    if ($ProxyUri) {
      $proxy = New-UpdateProxy -ProxyUri $ProxyUri
      $proxyState = Enable-SessionProxy -Proxy $proxy
      Write-Host "Proxy enabled: $($proxy.Address)" -ForegroundColor Cyan
    }

    # Fixed order: PowerShell comes last because its update affects the running session.
    foreach ($name in 'Modules', 'VSCode', 'Git', 'PowerShell') {
      if ($Component -notcontains $name) { continue }
      try {
        switch ($name) {
          'Modules' {
            $moduleTemp = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'PowerShellScriptServerUpdate'
            Update-GalleryModule -ModuleName $ModuleName -BlockedVersion $BlockedVersion -ModulePath $ModulePath -TempPath $moduleTemp
          }
          'VSCode' { Update-VSCode -InstallPath $VSCodePath -DownloadPath $DownloadPath -Proxy $proxy }
          'Git' { Update-GitForWindows -DownloadPath $DownloadPath -LogPath $LogPath -Proxy $proxy }
          'PowerShell' { Update-PowerShellCore -DownloadPath $DownloadPath -LogPath $LogPath -UseZip:$UsePowerShellZip -Proxy $proxy }
        }
      }
      catch {
        # One failing component must not stop the others.
        Write-Host "$name update failed. Error: $PSItem" -ForegroundColor Red
        New-UpdateResult -Component $name -Name $name -Status Failed -Message "$PSItem"
      }
    }
  }
  finally {
    if ($proxyState) { Restore-SessionProxy -State $proxyState }
    Write-Host "Log: $transcript"
    Stop-Transcript | Out-Null
  }
}
