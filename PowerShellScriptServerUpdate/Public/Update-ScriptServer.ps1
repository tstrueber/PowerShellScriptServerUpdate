function Update-ScriptServer {
  <#
  .SYNOPSIS
  Updates PowerShell 7, PowerShell Gallery modules, VS Code and Git for Windows on an admin workstation or script server.

  .DESCRIPTION
  Runs all four updates, or only those named with -Component. Needs an elevated PowerShell 7 session on Windows.
  Only software and modules that are already installed are updated. Nothing new is installed unless you use
  -InstallMissing. VS Code is closed during its update.

  Modules are saved for all users. Older versions of the processed modules are deleted from -ModulePath.
  The command returns one object per processed item and writes a transcript to -LogPath. When something was updated
  or failed, it also writes an HTML report with the old and new versions and the release notes in between.

  Settings can be stored in a configuration file, see -ConfigPath. Parameters on the command line win over the file.

  .PARAMETER Component
  What to update: Modules, VSCode, Git, PowerShell. Default: all of them.

  .PARAMETER ModuleName
  The PowerShell Gallery modules to keep current. Modules that are not installed are skipped.

  .PARAMETER InstallMissing
  Also installs the modules from -ModuleName that are not installed yet.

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

  .PARAMETER MailTo
  Recipients of the report. The mail is only sent when something was updated or failed. Needs -MailFrom and either
  -SmtpServer or the three -Graph parameters.

  .PARAMETER MailFrom
  Sender of the report. With Microsoft Graph, this is the mailbox that sends the mail.

  .PARAMETER SmtpServer
  Sends the report through this SMTP server.

  .PARAMETER SmtpPort
  Port of the SMTP server. Default: 25.

  .PARAMETER SmtpUseTls
  Encrypts the connection to the SMTP server with STARTTLS.

  .PARAMETER SmtpCredential
  Credentials for the SMTP server, if it needs any.

  .PARAMETER GraphTenantId
  Sends the report with Microsoft Graph: ID of the Microsoft 365 tenant.

  .PARAMETER GraphClientId
  Sends the report with Microsoft Graph: application ID of the app registration. It needs permission to send mail as
  -MailFrom.

  .PARAMETER GraphCertificateThumbprint
  Sends the report with Microsoft Graph: thumbprint of the certificate of the app registration. The certificate must be
  in the personal store of the computer or of the current account.

  .PARAMETER ConfigPath
  A JSON file with the settings of this computer. Its keys are the names of the other parameters. The default file is
  used when it exists. Use an empty string to ignore it. Keep the file in a folder that only administrators can write
  to. In the file, SmtpCredential is the path of a file created with Get-Credential | Export-Clixml.

  .EXAMPLE
  Update-ScriptServer

  Updates everything that is installed.

  .EXAMPLE
  Update-ScriptServer -Component PowerShell

  Updates only PowerShell 7.

  .EXAMPLE
  Update-ScriptServer -Component Modules -ModuleName ExchangeOnlineManagement, MicrosoftTeams

  Updates only the two named modules.

  .EXAMPLE
  Update-ScriptServer -MailTo admin@example.com -MailFrom server@example.com -SmtpServer mail.example.com

  Updates everything and mails a report when something changed.

  .EXAMPLE
  Update-ScriptServer -ConfigPath D:\Config\server01.json

  Uses the settings from this file instead of the default file.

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
    [ValidateNotNullOrEmpty()]
    [ValidateSet('Modules', 'VSCode', 'Git', 'PowerShell')]
    [string[]]$Component = @('Modules', 'VSCode', 'Git', 'PowerShell'),

    [ValidateNotNullOrEmpty()]
    [string[]]$ModuleName = @(
      'PackageManagement', 'AIPService', 'MicrosoftTeams', 'Microsoft.Graph', 'Microsoft.Graph.Beta',
      'ExchangeOnlineManagement', 'Microsoft.Online.Sharepoint.PowerShell', 'ORCA', 'Pnp.PowerShell',
      'MSCommerce', 'MSAL.PS', 'WhiteboardAdmin', 'ImportExcel'
    ),

    [switch]$InstallMissing,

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
    [string]$DownloadPath = "$env:ProgramFiles\PowerShellScriptServerUpdate\Downloads",

    [string[]]$MailTo,

    [string]$MailFrom,

    [string]$SmtpServer,

    [ValidateRange(1, 65535)]
    [int]$SmtpPort = 25,

    [switch]$SmtpUseTls,

    [pscredential]$SmtpCredential,

    [string]$GraphTenantId,

    [string]$GraphClientId,

    [string]$GraphCertificateThumbprint,

    [string]$ConfigPath = "$env:ProgramFiles\PowerShellScriptServerUpdate\config.json"
  )

  if ($ConfigPath -and ($PSBoundParameters.ContainsKey('ConfigPath') -or (Test-Path -LiteralPath $ConfigPath))) {
    $common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters + 'ConfigPath'
    $settings = Read-UpdateConfig -Path $ConfigPath -AllowedName ($MyInvocation.MyCommand.Parameters.Keys | Where-Object { $common -notcontains $_ })
    foreach ($name in $PSBoundParameters.Keys) { $settings[$name] = $PSBoundParameters[$name] }
    # Calling the command again lets PowerShell validate the values from the file like normal parameters.
    $settings.ConfigPath = ''
    Write-Host "Configuration: $ConfigPath"
    Update-ScriptServer @settings
    return
  }

  Assert-UpdateEnvironment
  Assert-MailSetting -MailTo $MailTo -MailFrom $MailFrom -SmtpServer $SmtpServer -GraphTenantId $GraphTenantId -GraphClientId $GraphClientId -GraphCertificateThumbprint $GraphCertificateThumbprint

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
    $results = [System.Collections.Generic.List[psobject]]::new()
    foreach ($name in 'Modules', 'VSCode', 'Git', 'PowerShell') {
      if ($Component -notcontains $name) { continue }
      try {
        $(switch ($name) {
          'Modules' {
            $moduleTemp = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath 'PowerShellScriptServerUpdate'
            Update-GalleryModule -ModuleName $ModuleName -BlockedVersion $BlockedVersion -ModulePath $ModulePath -TempPath $moduleTemp -InstallMissing:$InstallMissing
          }
          'VSCode' { Update-VSCode -InstallPath $VSCodePath -DownloadPath $DownloadPath -Proxy $proxy }
          'Git' { Update-GitForWindows -DownloadPath $DownloadPath -LogPath $LogPath -Proxy $proxy }
          'PowerShell' { Update-PowerShellCore -DownloadPath $DownloadPath -LogPath $LogPath -UseZip:$UsePowerShellZip -Proxy $proxy }
        }) | Add-ResultToList -List $results
      }
      catch {
        # One failing component must not stop the others.
        Write-Host "$name update failed. Error: $PSItem" -ForegroundColor Red
        New-UpdateResult -Component $name -Name $name -Status Failed -Message "$PSItem" | Add-ResultToList -List $results
      }
    }

    try {
      $report = New-UpdateReport -Result $results -TranscriptPath $transcript
      if ($report) {
        $reportPath = $transcript -replace '\.log$', '.html'
        Set-Content -LiteralPath $reportPath -Value $report.Html -Encoding utf8 -WhatIf:$false -Confirm:$false
        Write-Host "Report: $reportPath"
        if ($MailTo) {
          $mail = @{ To = $MailTo; From = $MailFrom; Subject = $report.Subject; Html = $report.Html }
          if ($SmtpServer) {
            Send-SmtpReport @mail -Server $SmtpServer -Port $SmtpPort -UseTls:$SmtpUseTls -Credential $SmtpCredential
          }
          else {
            Send-GraphReport @mail -TenantId $GraphTenantId -ClientId $GraphClientId -CertificateThumbprint $GraphCertificateThumbprint
          }
          Write-Host "Report sent to $($MailTo -join ', ')." -ForegroundColor Green
        }
      }
    }
    catch {
      Write-Host "The report failed. Error: $PSItem" -ForegroundColor Red
      New-UpdateResult -Component Report -Name 'Report' -Status Failed -Message "$PSItem"
    }
  }
  finally {
    if ($proxyState) { Restore-SessionProxy -State $proxyState }
    Write-Host "Log: $transcript"
    Stop-Transcript -WhatIf:$false -Confirm:$false | Out-Null
  }
}
