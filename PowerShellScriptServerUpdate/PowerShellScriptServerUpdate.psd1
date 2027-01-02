@{
  RootModule           = 'PowerShellScriptServerUpdate.psm1'
  ModuleVersion        = '3.0.0'
  GUID                 = '30bc051d-480f-4ba0-8a17-6aa9d9d599f2'
  Author               = 'tstrueber'
  Copyright            = '(c) 2026-2027 tstrueber. MIT License.'
  Description          = 'Keeps a Windows admin workstation or script server up to date: PowerShell 7, PowerShell Gallery modules for Microsoft 365 administration (including the Microsoft Graph sub-modules), Visual Studio Code with extensions, and Git for Windows. Requires an elevated PowerShell 7 session on Windows.'
  PowerShellVersion    = '7.2'
  CompatiblePSEditions = @('Core')
  FunctionsToExport    = @('Update-ScriptServer', 'Test-PowerShellUpdate')
  CmdletsToExport      = @()
  VariablesToExport    = @()
  AliasesToExport      = @()
  PrivateData          = @{
    PSData = @{
      Tags         = @('Windows', 'PSEdition_Core', 'Update', 'Microsoft365', 'MicrosoftGraph', 'ExchangeOnline', 'VSCode', 'Git', 'Admin')
      LicenseUri   = 'https://github.com/tstrueber/PowerShellScriptServerUpdate/blob/main/LICENSE'
      ProjectUri   = 'https://github.com/tstrueber/PowerShellScriptServerUpdate'
      ReleaseNotes = 'https://github.com/tstrueber/PowerShellScriptServerUpdate/blob/main/CHANGELOG.md'
    }
  }
}
