# PowerShellScriptServerUpdate

A PowerShell module that keeps a Windows admin workstation or script server up to date with one command:

- **Modules** from the PowerShell Gallery, including every Microsoft Graph sub-module
- **Visual Studio Code** and its extensions
- **Git for Windows**
- **PowerShell 7**, with winget or from the ZIP package

Requirements: Windows (x64), PowerShell 7.2 or later, administrator rights. Only software and modules that are already installed are updated.

## Installation

```powershell
Install-PSResource PowerShellScriptServerUpdate -Scope AllUsers
```

## Usage

Run these in an elevated PowerShell 7 window, not in the VS Code terminal. VS Code is closed while it is updated, so save your work first.

```powershell
# Show what would change
Update-ScriptServer -WhatIf

# Update everything
Update-ScriptServer

# Only one or some parts: PowerShell, Modules, VSCode, Git
Update-ScriptServer -Component PowerShell
Update-ScriptServer -Component VSCode, Git
Update-ScriptServer -Component Modules -ModuleName ExchangeOnlineManagement, MicrosoftTeams

# Also install modules from the list that are missing
Update-ScriptServer -Component Modules -ModuleName ORCA, ImportExcel -InstallMissing

# Never install certain versions
Update-ScriptServer -BlockedVersion @{ ExchangeOnlineManagement = '3.10.0' }

# Through a proxy, with your Windows credentials
Update-ScriptServer -ProxyUri http://proxy.example.com:8080

# Show only failures
Update-ScriptServer | Where-Object Status -eq Failed
```

`Get-Help Update-ScriptServer -Full` describes all parameters. Without `-ModuleName`, the installed modules of a default list for Microsoft 365 administration are updated. Older versions of all processed modules are **deleted** from `C:\Program Files\PowerShell\Modules`.

## Configuration file

Settings that differ from computer to computer belong in a `config.json`. The command loads `C:\Program Files\PowerShellScriptServerUpdate\config.json` when it exists. Updates never touch this file. Start with a copy of [config.example.json](PowerShellScriptServerUpdate/config.example.json), which contains all settings with their default values:

```powershell
$folder = "$env:ProgramFiles\PowerShellScriptServerUpdate"
New-Item $folder -ItemType Directory -Force
Copy-Item "$((Get-Module PowerShellScriptServerUpdate -ListAvailable)[0].ModuleBase)\config.example.json" "$folder\config.json"
notepad "$folder\config.json"
```

The keys are the parameter names of `Update-ScriptServer`. You only need the ones you want to change:

```json
{
  "ModuleName": ["ExchangeOnlineManagement", "MicrosoftTeams"],
  "BlockedVersion": { "ExchangeOnlineManagement": ["3.10.0"] },
  "ProxyUri": "http://proxy.example.com:8080",
  "LogPath": "D:\\Logs\\Updates",
  "MailTo": ["admin@example.com"],
  "MailFrom": "server@example.com",
  "SmtpServer": "mail.example.com"
}
```

- Parameters on the command line win over the file. `Update-ScriptServer -Component Git` only updates Git, with the proxy and mail settings from the file.
- `-ConfigPath D:\Config\server01.json` uses another file, and `-ConfigPath ''` ignores the default file.
- Write backslashes twice. Paths can contain variables such as `%ProgramFiles%`.
- Empty values (`""`) use the default. Unknown settings stop the command before anything is updated.
- Keep the file where only administrators can write, because it controls what runs with administrator rights.
- Passwords do not belong in the file. If the SMTP server needs a login, run `Get-Credential | Export-Clixml C:\...\smtp.xml` with the account that runs the updates, and set `SmtpCredential` to that path. Only this account can read it, and only on this computer.

## Report

When something was updated or failed, the command writes an HTML report next to the log. It lists the old and new version of each item and the release notes of all versions in between. They come from the GitHub releases of PowerShell, Git, VS Code and Microsoft Graph, and from the PowerShell Gallery for other modules. VS Code extensions only get a link to their changelog.

Add the mail parameters to send the report as well. Nothing is sent when everything was up to date.

**SMTP server**

```powershell
Update-ScriptServer -MailTo admin@example.com -MailFrom server@example.com -SmtpServer mail.example.com
```

The mail is sent with `Send-MailMessage`. `-SmtpPort`, `-SmtpUseTls` and `-SmtpCredential` are optional. Exchange Online is [retiring user name and password for SMTP](https://learn.microsoft.com/exchange/clients-and-mobile-in-exchange-online/deprecation-of-basic-authentication-exchange-online), so use Microsoft Graph for Microsoft 365 mailboxes.

**Microsoft Graph**

```powershell
Update-ScriptServer -MailTo admin@example.com -MailFrom server@example.com -GraphTenantId <tenant> -GraphClientId <app> -GraphCertificateThumbprint <thumbprint>
```

1. Create an app registration in Microsoft Entra ID and upload the public key of a certificate.
2. Install the certificate with its private key in the personal store of the computer.
3. Allow the app to send mail. Use [RBAC for Applications](https://learn.microsoft.com/exchange/permissions-exo/application-rbac) with the role `Application Mail.Send`, limited to the sender mailbox. The Graph permission `Mail.Send` also works, but lets the app send as every user.

A PowerShell update from the ZIP package is finished after the session ends. The report therefore lists it as started, and the result is in the install log.

## Structure

| Folder | Content |
| --- | --- |
| `Public` | The commands `Update-ScriptServer` and `Test-PowerShellUpdate` |
| `Private` | One file per component (`Update-PowerShellCore`, `Update-GalleryModule`, `Update-VSCode`, `Update-GitForWindows`), the report, and helpers |
| `Scripts` | `Install-PowerShellZip.ps1`, the separate script that replaces PowerShell after the session has ended |

## Safety checks

- Installers for VS Code and Git only run with a valid signature of the expected publisher. The PowerShell ZIP must match the SHA256 hash published with the release.
- Installers are stored below `C:\Program Files`, where only administrators can write.
- The ZIP update keeps all-users profiles and `powershell.config.json`, which includes the machine-wide execution policy. If it fails, the previous installation is restored.
- The module cleanup only compares versions inside the shared module folder, so the newest shared version always stays, unless you block it.

## Known limitations

- If files are still in use during the ZIP update, it stops the processes that use them, including other PowerShell sessions.
- Apart from profiles and configuration, files that you added to `C:\Program Files\PowerShell\7` yourself are not kept by the ZIP update.
- A module counts as up to date when any module folder holds the newest version, including your own profile. The shared copy can then stay on an older version.

## Coming from the script

| `Update-PS_Modules_VSCode.ps1` | Module |
| --- | --- |
| `-UpdatePSOnly` | `-Component PowerShell` |
| `-UpdateModulesOnly` | `-Component Modules` |
| `-UpdateVSCodeOnly` | `-Component VSCode` |
| `-UpdateGitOnly` | `-Component Git` |
| `-UpdatePSwithZipMethod` | `-UsePowerShellZip` |
| `-PostPowerShellUpdateCheck -ExpectedPowerShellVersion 7.6.1` | `Test-PowerShellUpdate 7.6.1` |
| `$O365Modules` | `-ModuleName` |
| `$ModuleVersionBlockList` | `-BlockedVersion` |
| Settings at the top of the script | `config.json` |
| `$useProxy`, `$proxyUrl`, `$proxyPort` | `-ProxyUri` |

## Publishing a release

1. Set `ModuleVersion` in `PowerShellScriptServerUpdate.psd1` and update `CHANGELOG.md`.
2. Store a PowerShell Gallery API key once as the repository secret `PSGALLERY_API_KEY`.
3. Push a tag with the same version, for example `v3.0.0`. The workflow tests the module and publishes it.

## Credits

The module update is based on [UpdateOffice365PowerShellModules.PS1](https://github.com/12Knocksinna/Office365itpros/blob/master/UpdateOffice365PowerShellModules.PS1) from the Office 365 for IT Pros repository.
MIT license, see [LICENSE](LICENSE).
