# Changelog

## 3.0.0 - unreleased

First version as a PowerShell module, based on `Update-PS_Modules_VSCode.ps1` 2.7. The script's history is kept in this repository.

- Settings are parameters. Editing the file is no longer needed.
- `-WhatIf` shows what would be updated.
- The command returns one result object per item, with a status such as `Updated`, `UpToDate` or `Failed`.
- A failed winget check, or a PowerShell installation that winget does not manage, is reported as `Failed`. The script reported "No newer PowerShell version found".
- A component that fails no longer stops the others.
- Errors are thrown. The script ended the session with `exit`.
- Logs go to `%ProgramData%\PowerShellScriptServerUpdate\Logs`. Downloads go to the temp folder of the current account instead of `C:\Temp`.
- The trust setting of the PowerShell Gallery and the proxy settings of the session are restored after the run.
