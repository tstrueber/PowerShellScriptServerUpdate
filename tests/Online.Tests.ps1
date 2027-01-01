# Checks the release note sources against the real services. Runs separately, because it depends on their availability.
Describe 'Release notes from the real services' -Tag Online {
  BeforeAll { Import-Module (Join-Path $PSScriptRoot '../PowerShellScriptServerUpdate/PowerShellScriptServerUpdate.psd1') -Force }
  It 'finds notes for <name>' -ForEach @(
    @{ component = 'PowerShell'; name = 'PowerShell 7'; old = '7.6.0'; new = '7.7.0' }
    @{ component = 'Git'; name = 'Git for Windows'; old = '2.55.0.1'; new = '2.56.1.1' }
    @{ component = 'VSCode'; name = 'Visual Studio Code'; old = '1.100.0'; new = '1.999.0' }
    @{ component = 'Modules'; name = 'Microsoft.Graph'; old = '2.30.0'; new = '2.999.0' }
    @{ component = 'Modules'; name = 'ExchangeOnlineManagement'; old = '3.7.0'; new = '3.9.0' }
  ) {
    $change = InModuleScope PowerShellScriptServerUpdate -Parameters @{ i = [pscustomobject]@{ Component = $component; Name = $name; PreviousVersion = $old; Version = $new } } { Get-ChangeNote -Item $i }
    Write-Host "$name $($change.Notes.Count) versions: $($change.Notes.Version -join ', ') $($change.Error)"
    $change.Error | Should -BeNullOrEmpty
    $change.Notes.Count | Should -BeGreaterThan 0
  }
  It 'builds a sample report' {
    $report = InModuleScope PowerShellScriptServerUpdate {
      New-UpdateReport -TranscriptPath 'C:\ProgramData\PowerShellScriptServerUpdate\Logs\sample.log' -Result @(
        New-UpdateResult -Component Modules -Name ExchangeOnlineManagement -Status Updated -PreviousVersion 3.7.0 -Version 3.9.0
        New-UpdateResult -Component Git -Name 'Git for Windows' -Status Updated -PreviousVersion 2.55.0.1 -Version 2.56.1.1
        New-UpdateResult -Component PowerShell -Name 'PowerShell 7' -Status Updated -PreviousVersion 7.6.0 -Version 7.7.0
      )
    }
    $report.Html | Should -Not -Match 'could not be loaded'
    Set-Content (Join-Path $PSScriptRoot '../sample-report.html') $report.Html
  }
}
