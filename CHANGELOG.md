# Changelog

## 3.0.0 - unreleased

First version as a PowerShell module, based on `Update-PS_Modules_VSCode.ps1` 2.7. The script's history is kept in this repository.

- Settings are parameters. Editing the file is no longer needed.
- Settings can also be stored in a `config.json`, which updates never overwrite. `config.example.json` is the template.
- `-WhatIf` shows what would be updated.
- The command returns one result object per item, with a status such as `Updated`, `UpToDate` or `Failed`.
- A failed winget check, or a PowerShell installation that winget does not manage, is reported as `Failed`. The script reported "No newer PowerShell version found".
- A component that fails no longer stops the others.
- Errors are thrown. The script ended the session with `exit`.
- Logs go to `%ProgramData%\PowerShellScriptServerUpdate\Logs`. Installers are downloaded to a folder below `C:\Program Files` instead of `C:\Temp`.
- The trust setting of the PowerShell Gallery and the proxy settings of the session are restored after the run.
- The ZIP update of PowerShell keeps all-users profiles and the machine-wide configuration. The script deleted them.
- The module cleanup no longer deletes the newest shared version when a newer copy exists in a user profile.
- Installers only run with a valid signature of the expected publisher. The PowerShell ZIP is checked against its published hash.
- Only installed software and modules are updated. The script also installed missing modules, which now needs `-InstallMissing`.
- An HTML report lists old and new versions with the release notes in between. It can be mailed through SMTP or Microsoft Graph.
- Updated VS Code extensions are listed with both versions.
- The ZIP update of PowerShell runs from its own file, `Scripts/Install-PowerShellZip.ps1`.
