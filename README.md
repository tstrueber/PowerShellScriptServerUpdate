# PowerShellScriptServerUpdate

A PowerShell module that keeps a Windows admin workstation or script server up to date with one command:

- **Modules** from the PowerShell Gallery, including every Microsoft Graph sub-module
- **Visual Studio Code** and its extensions
- **Git for Windows**
- **PowerShell 7**, with winget or from the ZIP package

Requirements: Windows (x64), PowerShell 7.2 or later, administrator rights. VS Code and Git are only updated when they are already installed.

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

# Only some components, or your own module list
Update-ScriptServer -Component VSCode, Git
Update-ScriptServer -Component Modules -ModuleName ExchangeOnlineManagement, MicrosoftTeams

# Never install certain versions
Update-ScriptServer -BlockedVersion @{ ExchangeOnlineManagement = '3.10.0' }

# Through a proxy, with your Windows credentials
Update-ScriptServer -ProxyUri http://proxy.example.com:8080

# Show only failures
Update-ScriptServer | Where-Object Status -eq Failed
```

`Get-Help Update-ScriptServer -Full` describes all parameters. Without `-ModuleName`, missing modules from the default list are **installed**, and older versions of all processed modules are **deleted** from `C:\Program Files\PowerShell\Modules`.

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
| `$useProxy`, `$proxyUrl`, `$proxyPort` | `-ProxyUri` |

## Publishing a release

1. Set `ModuleVersion` in `PowerShellScriptServerUpdate.psd1` and update `CHANGELOG.md`.
2. Store a PowerShell Gallery API key once as the repository secret `PSGALLERY_API_KEY`.
3. Push a tag with the same version, for example `v3.0.0`. The workflow tests the module and publishes it.

## Credits

The module update is based on [UpdateOffice365PowerShellModules.PS1](https://github.com/12Knocksinna/Office365itpros/blob/master/UpdateOffice365PowerShellModules.PS1) from the Office 365 for IT Pros repository.
MIT license, see [LICENSE](LICENSE).
