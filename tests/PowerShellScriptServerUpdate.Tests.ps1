BeforeAll {
  Import-Module (Join-Path $PSScriptRoot '../PowerShellScriptServerUpdate/PowerShellScriptServerUpdate.psd1') -Force

  function New-FakeModule([string]$Root, [string]$Name, [string]$Version) {
    $folder = Join-Path $Root $Name $Version
    New-Item -Path $folder -ItemType Directory -Force | Out-Null
    New-ModuleManifest -Path (Join-Path $folder "$Name.psd1") -ModuleVersion $Version
  }
}

Describe 'Module' {
  It 'has a valid manifest and exports only the public commands' {
    { Test-ModuleManifest (Join-Path $PSScriptRoot '../PowerShellScriptServerUpdate/PowerShellScriptServerUpdate.psd1') -ErrorAction Stop } | Should -Not -Throw
    (Get-Command -Module PowerShellScriptServerUpdate).Name | Sort-Object | Should -Be 'Test-PowerShellUpdate', 'Update-ScriptServer'
  }
  It 'documents every parameter of <_>' -ForEach 'Update-ScriptServer', 'Test-PowerShellUpdate' {
    $common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters
    foreach ($name in (Get-Command $_).Parameters.Keys | Where-Object { $_ -notin $common }) {
      (Get-Help $_ -Parameter $name).description.Text | Should -Not -BeNullOrEmpty -Because $name
    }
  }
}

Describe 'Test-PowerShellUpdate' {
  It 'compares with the running version' {
    Test-PowerShellUpdate -ExpectedVersion 7.0.0 | Should -BeTrue
    Test-PowerShellUpdate -ExpectedVersion 99.0.0-preview.1 | Should -BeFalse
    { Test-PowerShellUpdate -ExpectedVersion abc } | Should -Throw
  }
}

Describe 'Update-ScriptServer' {
  BeforeEach {
    Mock Assert-UpdateEnvironment -ModuleName PowerShellScriptServerUpdate
    Mock Update-GalleryModule { [pscustomobject]@{ Component = 'Modules'; Status = 'UpToDate' } } -ModuleName PowerShellScriptServerUpdate
    Mock Update-VSCode { throw 'boom' } -ModuleName PowerShellScriptServerUpdate
    Mock Update-GitForWindows { [pscustomobject]@{ Component = 'Git'; Status = 'UpToDate' } } -ModuleName PowerShellScriptServerUpdate
    Mock Update-PowerShellCore { [pscustomobject]@{ Component = 'PowerShell'; Status = 'UpToDate' } } -ModuleName PowerShellScriptServerUpdate
    $script:paths = @{ LogPath = "$TestDrive/log"; DownloadPath = "$TestDrive/dl"; ModulePath = "$TestDrive/mod"; VSCodePath = "$TestDrive/code" }
  }
  It 'runs all components in order and continues after a failure' {
    $result = Update-ScriptServer @paths
    $result.Component | Should -Be 'Modules', 'VSCode', 'Git', 'PowerShell'
    $result.Status | Should -Be 'UpToDate', 'Failed', 'UpToDate', 'UpToDate'
    Get-ChildItem "$TestDrive/log" | Should -Not -BeNullOrEmpty
  }
  It 'runs only the selected component' {
    (Update-ScriptServer -Component Git @paths).Component | Should -Be 'Git'
  }
  It 'restores the proxy settings of the session' {
    $before = $env:HTTPS_PROXY
    Mock Update-GitForWindows { $global:SeenProxy = $env:HTTPS_PROXY } -ModuleName PowerShellScriptServerUpdate
    Update-ScriptServer -Component Git -ProxyUri 'proxy.example.com:8080' @paths
    $global:SeenProxy | Should -Be 'http://proxy.example.com:8080'
    Remove-Variable SeenProxy -Scope Global
    $env:HTTPS_PROXY | Should -Be $before
  }
}

Describe 'Gallery modules' {
  BeforeEach {
    $script:root = Join-Path $TestDrive ([guid]::NewGuid())
    New-Item $root -ItemType Directory | Out-Null
    $script:oldPath = $env:PSModulePath
    $env:PSModulePath = $root + [System.IO.Path]::PathSeparator + $env:PSModulePath
    $script:arguments = @{ ModuleName = 'FakeMod'; BlockedVersion = @{ FakeMod = @('3.0.0') }; ModulePath = $root; TempPath = "$TestDrive/tmp" }

    Mock Get-PSRepository { [pscustomobject]@{ InstallationPolicy = 'Untrusted' } } -ModuleName PowerShellScriptServerUpdate
    Mock Set-PSRepository -ModuleName PowerShellScriptServerUpdate
    Mock Find-Module { '1.0.0', '2.0.0', '3.0.0' | ForEach-Object { [pscustomobject]@{ Version = $_ } } } -ModuleName PowerShellScriptServerUpdate
    Mock Save-Module {
      $folder = Join-Path $Path $Name $RequiredVersion
      New-Item $folder -ItemType Directory -Force | Out-Null
      New-ModuleManifest (Join-Path $folder "$Name.psd1") -ModuleVersion $RequiredVersion
    } -ModuleName PowerShellScriptServerUpdate
  }
  AfterEach { $env:PSModulePath = $oldPath }

  It 'updates to the newest allowed version and removes old and blocked versions' {
    New-FakeModule $root FakeMod 1.0.0
    New-FakeModule $root FakeMod 3.0.0
    $result = InModuleScope PowerShellScriptServerUpdate -Parameters @{ a = $arguments } { Update-GalleryModule @a }
    (Get-ChildItem (Join-Path $root FakeMod)).Name | Should -Be '2.0.0'
    $result.Status | Should -Be 'Removed', 'Updated', 'Removed'
  }
  It 'installs a missing module and restores the repository policy' {
    $result = InModuleScope PowerShellScriptServerUpdate -Parameters @{ a = $arguments } { Update-GalleryModule @a }
    $result.Status | Should -Be 'Installed'
    Should -Invoke Set-PSRepository -ModuleName PowerShellScriptServerUpdate -ParameterFilter { $InstallationPolicy -eq 'Untrusted' } -Times 1 -Exactly
  }
  It 'changes nothing with -WhatIf' {
    New-FakeModule $root FakeMod 1.0.0
    New-FakeModule $root FakeMod 3.0.0
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ a = $arguments } { Update-GalleryModule @a -WhatIf } | Out-Null
    (Get-ChildItem (Join-Path $root FakeMod)).Name | Should -Be '1.0.0', '3.0.0'
    Should -Invoke Save-Module -ModuleName PowerShellScriptServerUpdate -Times 0 -Exactly
    Should -Invoke Set-PSRepository -ModuleName PowerShellScriptServerUpdate -Times 0 -Exactly
  }
  It 'never deletes outside the managed folder' {
    New-FakeModule $root FakeMod 1.0.0
    $outside = Join-Path $root FakeMod 1.0.0
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ p = $outside; r = "$root-other" } {
      Remove-InstalledModuleFolder -ModuleName FakeMod -ModuleVersion 1.0.0 -ModuleBasePath $p -AllowedRootPath $r
    } | Should -BeFalse
    $outside | Should -Exist
  }
}

Describe 'Git' {
  It 'parses <text>' -ForEach @(
    @{ text = '2.47.1.windows.1'; file = '2.47.1'; comparable = '2.47.1.1' }
    @{ text = '2.47.1.windows.2'; file = '2.47.1.2'; comparable = '2.47.1.2' }
  ) {
    $version = InModuleScope PowerShellScriptServerUpdate -Parameters @{ t = $text } { ConvertTo-GitVersion $t }
    $version.FileVersion | Should -Be $file
    $version.Comparable | Should -Be ([version]$comparable)
  }
  It 'installs a newer version and reports a failing installer' {
    Mock Get-Command { [pscustomobject]@{ Source = 'Invoke-FakeGit' } } -ModuleName PowerShellScriptServerUpdate -ParameterFilter { $Name -eq 'git.exe' }
    Mock Get-GitHubVersion { '2.48.0.windows.1' } -ModuleName PowerShellScriptServerUpdate
    Mock Save-FileDownload { $true } -ModuleName PowerShellScriptServerUpdate
    Mock Start-Process { [pscustomobject]@{ ExitCode = $global:FakeExitCode } } -ModuleName PowerShellScriptServerUpdate
    function global:Invoke-FakeGit { 'git version 2.47.1.windows.2' }
    try {
      InModuleScope PowerShellScriptServerUpdate { $global:FakeExitCode = 0; Update-GitForWindows -DownloadPath x -LogPath x } | ForEach-Object Status | Should -Be 'Updated'
      InModuleScope PowerShellScriptServerUpdate { $global:FakeExitCode = 5; Update-GitForWindows -DownloadPath x -LogPath x } | ForEach-Object Status | Should -Be 'Failed'
      Should -Invoke Save-FileDownload -ModuleName PowerShellScriptServerUpdate -ParameterFilter { $Url -like '*/v2.48.0.windows.1/Git-2.48.0-64-bit.exe' }
    }
    finally {
      Remove-Item function:global:Invoke-FakeGit
      Remove-Variable FakeExitCode -Scope Global
    }
  }
}

Describe 'PowerShell via winget' {
  It '<case> is reported as <status>' -ForEach @(
    @{ case = 'a successful upgrade'; upgradeList = 0, 'Microsoft.PowerShell'; list = 0, 'Microsoft.PowerShell'; upgrade = 0; status = 'Updated' }
    @{ case = 'a failed upgrade'; upgradeList = 0, 'Microsoft.PowerShell'; list = 0, 'Microsoft.PowerShell'; upgrade = 1; status = 'Failed' }
    @{ case = 'no upgrade'; upgradeList = -1978335212, ''; list = 0, 'Microsoft.PowerShell'; upgrade = 0; status = 'UpToDate' }
    @{ case = 'an unmanaged installation'; upgradeList = -1978335212, ''; list = -1978335212, ''; upgrade = 0; status = 'Failed' }
    @{ case = 'a failed check'; upgradeList = 5, ''; list = 0, 'Microsoft.PowerShell'; upgrade = 0; status = 'Failed' }
  ) {
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ c = $_ } {
      Mock Invoke-Winget {
        if ($Arguments[0] -eq 'upgrade') { return [pscustomobject]@{ ExitCode = $c.upgrade; Output = '' } }
        $answer = if ($Arguments -contains '--upgrade-available') { $c.upgradeList } else { $c.list }
        [pscustomobject]@{ ExitCode = $answer[0]; Output = $answer[1] }
      }
      (Update-PowerShellWithWinget -WingetPath x).Status | Should -Be $c.status
    }
  }
}

Describe 'PowerShell via ZIP' {
  It 'builds a helper script without syntax errors, also for paths with quotes' {
    Mock Start-Process { $global:HelperArguments = $ArgumentList } -ModuleName PowerShellScriptServerUpdate
    try {
      InModuleScope PowerShellScriptServerUpdate { Invoke-PowerShellZipInstall -ZipPath "C:\it's\a.zip" -DestinationPath 'C:\x\7' -InstallLogPath 'C:\x\l.log' }
      $code = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($global:HelperArguments[-1]))
      $errors = $null
      [System.Management.Automation.Language.Parser]::ParseInput($code, [ref]$null, [ref]$errors) | Out-Null
      $errors | Should -BeNullOrEmpty
      $code | Should -Match ([regex]::Escape("'C:\it''s\a.zip'"))
    }
    finally {
      Remove-Variable HelperArguments -Scope Global -ErrorAction SilentlyContinue
    }
  }
}
