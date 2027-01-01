# Checks release notes, signatures and hashes against the real services. Runs separately, because it depends on their availability.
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

Describe 'Installers from the real services' -Tag Online {
  BeforeAll { Import-Module (Join-Path $PSScriptRoot '../PowerShellScriptServerUpdate/PowerShellScriptServerUpdate.psd1') -Force }
  It 'accepts the signature of the current Git installer' {
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ folder = "$TestDrive" } {
      $tag = Get-GitHubVersion -Url 'https://github.com/git-for-windows/git/releases/latest' -MaxTries 2 -WaitTimeSeconds 5
      $file = "Git-$((ConvertTo-GitVersion $tag).FileVersion)-64-bit.exe"
      Save-FileDownload -Url "https://github.com/git-for-windows/git/releases/download/v$tag/$file" -Destination "$folder/$file" -MaxTries 3 | Should -BeTrue
      { Assert-InstallerSignature -Path "$folder/$file" -Publisher 'Johannes Schindelin' } | Should -Not -Throw
    }
  }
  It 'accepts the signature of the current VS Code installer' {
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ folder = "$TestDrive" } {
      Save-FileDownload -Url 'https://code.visualstudio.com/sha/download?build=stable&os=win32-x64' -Destination "$folder/code.exe" -MaxTries 3 | Should -BeTrue
      { Assert-InstallerSignature -Path "$folder/code.exe" -Publisher 'Microsoft Corporation' } | Should -Not -Throw
    }
  }
  It 'matches the PowerShell ZIP with its published hash' {
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ folder = "$TestDrive" } {
      $version = Get-GitHubVersion -Url 'https://github.com/PowerShell/PowerShell/releases/latest' -MaxTries 2 -WaitTimeSeconds 5
      $url = "https://github.com/PowerShell/PowerShell/releases/download/v$version"
      $file = "PowerShell-$version-win-x64.zip"
      Save-FileDownload -Url "$url/hashes.sha256" -Destination "$folder/hashes" -MaxTries 3 | Should -BeTrue
      Save-FileDownload -Url "$url/$file" -Destination "$folder/$file" -MaxTries 3 | Should -BeTrue
      { Assert-FileHash -Path "$folder/$file" -ExpectedHash (Get-PublishedHash "$folder/hashes" $file) } | Should -Not -Throw
    }
  }
}
