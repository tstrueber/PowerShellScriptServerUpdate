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
  BeforeAll {
    # Pester cannot evaluate the dynamic parameters of the real Set-PSRepository, so the mock replaces a plain function.
    InModuleScope PowerShellScriptServerUpdate { function script:Set-PSRepository { param($Name, $InstallationPolicy) } }
  }
  AfterAll {
    InModuleScope PowerShellScriptServerUpdate { Remove-Item function:script:Set-PSRepository }
  }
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
  It 'keeps the newest shared version when a newer copy exists elsewhere' {
    $private = Join-Path $TestDrive ([guid]::NewGuid())
    New-FakeModule $root FakeMod 1.0.0
    New-FakeModule $root FakeMod 1.5.0
    New-FakeModule $private FakeMod 2.0.0
    $env:PSModulePath = $private + [System.IO.Path]::PathSeparator + $env:PSModulePath
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ a = $arguments } { Update-GalleryModule @a } | Out-Null
    (Get-ChildItem (Join-Path $root FakeMod)).Name | Should -Be '1.5.0'
    Join-Path $private FakeMod 2.0.0 | Should -Exist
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
    Mock Assert-InstallerSignature -ModuleName PowerShellScriptServerUpdate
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

Describe 'Download checks' {
  BeforeAll {
    # Get-AuthenticodeSignature only exists on Windows, so the tests always use a replacement.
    InModuleScope PowerShellScriptServerUpdate { function script:Get-AuthenticodeSignature { param($LiteralPath, $ErrorAction) $global:FakeSignature } }
    function New-FakeSignature([string]$Status, [string]$Subject) {
      $key = [System.Security.Cryptography.RSA]::Create(2048)
      $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new($Subject, $key, 'SHA256', [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
      $certificate = $request.CreateSelfSigned([DateTimeOffset]::Now.AddDays(-1), [DateTimeOffset]::Now.AddDays(1))
      [pscustomobject]@{ Status = $Status; SignerCertificate = $certificate }
    }
  }
  AfterAll {
    InModuleScope PowerShellScriptServerUpdate { Remove-Item function:script:Get-AuthenticodeSignature }
    Remove-Variable FakeSignature -Scope Global -ErrorAction SilentlyContinue
  }
  It 'accepts only a valid signature of the expected publisher (<status>, <subject>)' -ForEach @(
    @{ status = 'Valid'; subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, C=US'; ok = $true }
    @{ status = 'Valid'; subject = 'CN=Microsoft Corporation Fake, O=Microsoft Corporation'; ok = $false }
    @{ status = 'HashMismatch'; subject = 'CN=Microsoft Corporation'; ok = $false }
    @{ status = 'NotSigned'; subject = 'CN=Microsoft Corporation'; ok = $false }
  ) {
    $global:FakeSignature = New-FakeSignature $status $subject
    $check = { InModuleScope PowerShellScriptServerUpdate { Assert-InstallerSignature -Path x -Publisher 'Microsoft Corporation' } }
    if ($ok) { $check | Should -Not -Throw } else { $check | Should -Throw '*was not run*' }
  }
  It 'does not run an installer with a bad signature' {
    Mock Get-Command { [pscustomobject]@{ Source = 'Invoke-FakeGit' } } -ModuleName PowerShellScriptServerUpdate -ParameterFilter { $Name -eq 'git.exe' }
    Mock Get-GitHubVersion { '2.48.0.windows.1' } -ModuleName PowerShellScriptServerUpdate
    Mock Save-FileDownload { $true } -ModuleName PowerShellScriptServerUpdate
    Mock Start-Process -ModuleName PowerShellScriptServerUpdate
    $global:FakeSignature = New-FakeSignature 'NotSigned' 'CN=x'
    function global:Invoke-FakeGit { 'git version 2.47.1.windows.2' }
    try { $result = InModuleScope PowerShellScriptServerUpdate { Update-GitForWindows -DownloadPath x -LogPath x } }
    finally { Remove-Item function:global:Invoke-FakeGit }
    $result.Status | Should -Be 'Failed'
    Should -Invoke Start-Process -ModuleName PowerShellScriptServerUpdate -Times 0 -Exactly
  }
  It 'finds the published hash in a UTF-16 list, as PowerShell publishes it' {
    $list = Join-Path $TestDrive 'hashes.sha256'
    [System.IO.File]::WriteAllText($list, "$('a' * 64) *PowerShell-7.7.1-win-arm64.zip`r`n$('b' * 64) *PowerShell-7.7.1-win-x64.zip`r`n", [System.Text.Encoding]::Unicode)
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ l = $list } { Get-PublishedHash $l 'PowerShell-7.7.1-win-x64.zip' } | Should -Be ('B' * 64)
    { InModuleScope PowerShellScriptServerUpdate -Parameters @{ l = $list } { Get-PublishedHash $l 'other.zip' } } | Should -Throw
  }
  It 'rejects a file with another hash' {
    $file = Join-Path $TestDrive 'file.bin'
    Set-Content $file 'content'
    $hash = (Get-FileHash $file).Hash
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ f = $file; h = $hash } {
      { Assert-FileHash $f $h } | Should -Not -Throw
      { Assert-FileHash $f ('0' * 64) } | Should -Throw
    }
  }
}

Describe 'PowerShell via ZIP' {
  BeforeEach {
    # Runs the real helper script in its own process against temporary folders.
    $script:base = Join-Path $TestDrive "it's $([guid]::NewGuid())"
    $script:target = Join-Path $base '7'
    $source = Join-Path $base 'source'
    New-Item $target, $source -ItemType Directory -Force | Out-Null
    Set-Content (Join-Path $target 'pwsh.txt') 'old'
    Set-Content (Join-Path $target 'profile.ps1') 'all hosts'
    Set-Content (Join-Path $target 'Microsoft.VSCode_profile.ps1') 'vscode'
    Set-Content (Join-Path $target 'powershell.config.json') '{"Microsoft.PowerShell:ExecutionPolicy":"AllSigned","ExperimentalFeatures":["One"]}'
    Set-Content (Join-Path $source 'pwsh.txt') 'new'
    Set-Content (Join-Path $source 'powershell.config.json') '{"Microsoft.PowerShell:ExecutionPolicy":"RemoteSigned","NewSetting":true}'
    $script:zip = Join-Path $base 'p.zip'
    [System.IO.Compression.ZipFile]::CreateFromDirectory($source, $zip)
    $script:log = Join-Path $base 'install.log'

    Mock Start-Process { $global:HelperArguments = $ArgumentList } -ModuleName PowerShellScriptServerUpdate
    function Invoke-Helper([string]$Hash) {
      InModuleScope PowerShellScriptServerUpdate -Parameters @{ z = $zip; h = $Hash; d = $target; l = $log } {
        Invoke-PowerShellZipInstall -ZipPath $z -ExpectedHash $h -DestinationPath $d -InstallLogPath $l
      }
      $code = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($global:HelperArguments[-1]))
      $code = $code -replace '(?m)^\$parentPid\s*=.*$', '$parentPid = 2147483647' # do not wait for the test run
      $file = Join-Path $base 'helper.ps1'
      Set-Content $file $code
      $shell = if ($IsWindows) { 'powershell.exe' } else { 'pwsh' }
      & $shell -NoProfile -ExecutionPolicy Bypass -File $file | Out-Null
      $LASTEXITCODE
    }
  }
  AfterEach { Remove-Variable HelperArguments -Scope Global -ErrorAction SilentlyContinue }

  It 'replaces the installation and keeps profiles and configuration' {
    Invoke-Helper (Get-FileHash $zip).Hash | Should -Be 0
    Get-Content (Join-Path $target 'pwsh.txt') | Should -Be 'new'
    Get-Content (Join-Path $target 'profile.ps1') | Should -Be 'all hosts'
    Get-Content (Join-Path $target 'Microsoft.VSCode_profile.ps1') | Should -Be 'vscode'
    $config = Get-Content (Join-Path $target 'powershell.config.json') -Raw | ConvertFrom-Json -AsHashtable
    $config['Microsoft.PowerShell:ExecutionPolicy'] | Should -Be 'AllSigned'
    , $config['ExperimentalFeatures'] | Should -BeOfType [array]
    $config['NewSetting'] | Should -BeTrue
    Get-ChildItem $base -Filter '7_old_*' | Should -BeNullOrEmpty
  }
  It 'keeps the old installation when the ZIP is <case>' -ForEach @(@{ case = 'changed' }, @{ case = 'damaged' }) {
    if ($case -eq 'damaged') {
      Set-Content $zip 'not a zip'
      $hash = (Get-FileHash $zip).Hash
    }
    else { $hash = '0' * 64 }
    Invoke-Helper $hash | Should -Be 1
    Get-Content (Join-Path $target 'pwsh.txt') | Should -Be 'old'
    Get-Content (Join-Path $target 'profile.ps1') | Should -Be 'all hosts'
    Get-ChildItem $base -Filter '7_old_*' | Should -BeNullOrEmpty
  }
}
