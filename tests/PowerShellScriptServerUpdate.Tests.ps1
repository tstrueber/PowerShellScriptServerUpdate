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

Describe 'Configuration file' {
  BeforeEach {
    Mock Assert-UpdateEnvironment -ModuleName PowerShellScriptServerUpdate
    Mock Update-GalleryModule { $global:Seen = @{} + $PesterBoundParameters } -ModuleName PowerShellScriptServerUpdate
    Mock Update-GitForWindows { $global:Seen = @{ LogPath = $LogPath; Proxy = "$($Proxy.Address)" } } -ModuleName PowerShellScriptServerUpdate
    $global:Seen = $null
    $script:file = Join-Path $TestDrive 'config.json'
    $script:paths = @{ LogPath = "$TestDrive/log"; DownloadPath = "$TestDrive/dl"; ModulePath = "$TestDrive/mod" }
  }
  AfterAll { Remove-Variable Seen -Scope Global }

  It 'provides the settings, and the command line wins' {
    $env:UPDATE_TEST = "$TestDrive"
    Set-Content $file '{ "Component": ["Modules"], "ModuleName": ["A", "B"], "InstallMissing": true, "LogPath": "%UPDATE_TEST%/fromfile", "ModulePath": "wrong",
      "BlockedVersion": { "exchangeonlinemanagement": ["3.10"] } }'
    Update-ScriptServer -ConfigPath $file -ModulePath "$TestDrive/mod" -DownloadPath "$TestDrive/dl" -InstallMissing:$false
    Remove-Item Env:UPDATE_TEST
    $Seen.ModuleName | Should -Be 'A', 'B'
    $Seen.ModulePath | Should -Be "$TestDrive/mod"
    [bool]$Seen.InstallMissing | Should -BeFalse
    $Seen.BlockedVersion['ExchangeOnlineManagement'] | Should -Be '3.10'
    Get-ChildItem "$TestDrive/fromfile" | Should -Not -BeNullOrEmpty
  }
  It 'is found at the default location and can be ignored' {
    $before = $env:ProgramFiles
    $folder = Join-Path $TestDrive 'pf' 'PowerShellScriptServerUpdate'
    New-Item $folder -ItemType Directory | Out-Null
    Set-Content (Join-Path $folder 'config.json') '{ "ProxyUri": "proxy.example.com:8080" }'
    try {
      $env:ProgramFiles = Join-Path $TestDrive 'pf'
      Update-ScriptServer -Component Git @paths
      $Seen.Proxy | Should -Be 'http://proxy.example.com:8080/'
      Update-ScriptServer -Component Git @paths -ConfigPath ''
      $Seen.Proxy | Should -BeNullOrEmpty
    }
    finally { $env:ProgramFiles = if ($null -eq $before) { [NullString]::Value } else { $before } }
  }
  It 'stops before updating: <case>' -ForEach @(
    @{ case = 'missing file'; json = $null; message = '*not found*' }
    @{ case = 'no JSON'; json = '{ "LogPath": "C:\Logs" }'; message = '*not valid JSON*twice*' }
    @{ case = 'single backslash that JSON accepts'; json = '{ "LogPath": "C:\temp" }'; message = '*control character*' }
    @{ case = 'no object'; json = '["Modules"]'; message = '*one JSON object*' }
    @{ case = 'unknown setting'; json = '{ "Proxy": "x" }'; message = "*Unknown setting 'Proxy'*ProxyUri*" }
    @{ case = 'unknown component'; json = '{ "Component": ["Modul"] }'; message = '*Component*Modul*' }
    @{ case = 'empty module list'; json = '{ "ModuleName": [] }'; message = '*ModuleName*' }
    @{ case = 'port out of range'; json = '{ "SmtpPort": 99999 }'; message = '*SmtpPort*' }
    @{ case = 'version without quotes'; json = '{ "BlockedVersion": { "A": [3.10] } }'; message = '*quotes*' }
    @{ case = 'password in the file'; json = '{ "SmtpCredential": { "Password": "x" } }'; message = '*Do not store passwords*' }
  ) {
    Remove-Item $file -ErrorAction Ignore
    if ($json) { Set-Content $file $json }
    { Update-ScriptServer -ConfigPath $file } | Should -Throw $message
    $Seen | Should -BeNullOrEmpty
  }
  It 'reads the SMTP credentials from a separate file' {
    $credentialFile = Join-Path $TestDrive 'smtp.xml'
    [pscredential]::new('user', (ConvertTo-SecureString 'secret' -AsPlainText -Force)) | Export-Clixml $credentialFile
    Set-Content $file (@{ SmtpCredential = $credentialFile } | ConvertTo-Json)
    $settings = InModuleScope PowerShellScriptServerUpdate -Parameters @{ f = $file } { Read-UpdateConfig -Path $f -AllowedName SmtpCredential }
    $settings.SmtpCredential.GetNetworkCredential().Password | Should -Be 'secret'
  }
  It 'has an example with every setting and the default values' {
    $example = Join-Path $PSScriptRoot '../PowerShellScriptServerUpdate/config.example.json'
    $common = [System.Management.Automation.PSCmdlet]::CommonParameters + [System.Management.Automation.PSCmdlet]::OptionalCommonParameters + 'ConfigPath'
    $names = (Get-Command Update-ScriptServer).Parameters.Keys | Where-Object { $_ -notin $common }
    (Get-Content $example -Raw | ConvertFrom-Json).PSObject.Properties.Name | Should -Be $names
    Update-ScriptServer -Component Modules @paths -ConfigPath ''
    $default = $Seen
    Update-ScriptServer -Component Modules @paths -ConfigPath $example
    $Seen.ModuleName | Should -Be $default.ModuleName
    $Seen.BlockedVersion.ExchangeOnlineManagement | Should -Be $default.BlockedVersion.ExchangeOnlineManagement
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
    # Without the other module folders, because the computer may have Microsoft.Graph installed.
    $env:PSModulePath = $root + [System.IO.Path]::PathSeparator + (Join-Path $PSHOME 'Modules')
    $script:arguments = @{ InstallMissing = $true; ModuleName = 'FakeMod'; BlockedVersion = @{ FakeMod = @('3.0.0') }; ModulePath = $root; TempPath = "$TestDrive/tmp" }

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
  It 'skips modules that are not installed, unless -InstallMissing is used' {
    $arguments.InstallMissing = $false
    $result = InModuleScope PowerShellScriptServerUpdate -Parameters @{ a = $arguments } { Update-GalleryModule @a }
    $result.Status | Should -Be 'Skipped'
    Should -Invoke Find-Module -ModuleName PowerShellScriptServerUpdate -Times 0 -Exactly
    Join-Path $root FakeMod | Should -Not -Exist
  }
  It 'still replaces a module of which only a blocked version is installed' {
    $arguments.InstallMissing = $false
    New-FakeModule $root FakeMod 3.0.0
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ a = $arguments } { Update-GalleryModule @a } | Out-Null
    (Get-ChildItem (Join-Path $root FakeMod)).Name | Should -Be '2.0.0'
  }
  It 'handles Microsoft Graph sub-modules: <case>' -ForEach @(
    @{ case = 'nothing installed'; installed = @(); expected = @() }
    @{ case = 'one sub-module installed'; installed = @('Microsoft.Graph.Users'); expected = @('Microsoft.Graph.Users') }
    @{ case = 'the meta module installed'; installed = @('Microsoft.Graph'); expected = @('Microsoft.Graph.Groups', 'Microsoft.Graph.Users', 'Microsoft.Graph') }
  ) {
    Mock Get-GraphSubModuleNames { 'Microsoft.Graph.Groups', 'Microsoft.Graph.Users' } -ModuleName PowerShellScriptServerUpdate
    foreach ($module in $installed) { New-FakeModule $root $module 1.0.0 }
    $list = InModuleScope PowerShellScriptServerUpdate -Parameters @{ r = $root } { Resolve-ModuleList -ModuleName 'Microsoft.Graph' -ModulePath $r }
    @($list | Where-Object Process).Name | Should -Be $expected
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

Describe '-WhatIf with a configuration file' {
  It 'installs nothing and closes the transcript' {
    Mock Assert-UpdateEnvironment -ModuleName PowerShellScriptServerUpdate
    Mock Get-Command { [pscustomobject]@{ Source = 'Invoke-FakeGit' } } -ModuleName PowerShellScriptServerUpdate -ParameterFilter { $Name -eq 'git.exe' }
    Mock Get-GitHubVersion { '2.48.0.windows.1' } -ModuleName PowerShellScriptServerUpdate
    Mock Save-FileDownload { $true } -ModuleName PowerShellScriptServerUpdate
    function global:Invoke-FakeGit { 'git version 2.47.1.windows.2' }
    Set-Content "$TestDrive/config.json" '{ "Component": "Git" }'
    try {
      (Update-ScriptServer -ConfigPath "$TestDrive/config.json" -LogPath "$TestDrive/log" -DownloadPath "$TestDrive/dl" -WhatIf).Status | Should -Be 'WhatIf'
      Should -Invoke Save-FileDownload -ModuleName PowerShellScriptServerUpdate -Times 0 -Exactly
      Get-Content "$TestDrive/log/*.log" -Raw | Should -Match '\*{10}\s*$'
    }
    finally { Remove-Item function:global:Invoke-FakeGit }
  }
}

Describe 'PowerShell via winget' {
  It '<case> is reported as <status>' -ForEach @(
    @{ case = 'a successful upgrade'; upgradeList = 0, 'PowerShell Microsoft.PowerShell 7.6.0.0 7.6.1.0 winget'; list = 0, 'Microsoft.PowerShell'; upgrade = 0; status = 'Updated'; version = '7.6.1' }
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
      $result = Update-PowerShellWithWinget -WingetPath x
      $result.Status | Should -Be $c.status
      if ($c.version) { $result.Version | Should -Be $c.version }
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

    function Invoke-Helper([string]$Hash) {
      $file = Join-Path $PSScriptRoot '../PowerShellScriptServerUpdate/Scripts/Install-PowerShellZip.ps1'
      $shell = if ($IsWindows) { 'powershell.exe' } else { 'pwsh' }
      & $shell -NoProfile -ExecutionPolicy Bypass -File $file -ParentProcessId 2147483647 -ZipPath $zip -ExpectedHash $Hash -DestinationPath $target -InstallLogPath $log | Out-Null
      $LASTEXITCODE
    }
  }

  It 'starts the separate script with quoted paths' {
    Mock Start-Process { $global:HelperArguments = $ArgumentList -join ' ' } -ModuleName PowerShellScriptServerUpdate
    try {
      InModuleScope PowerShellScriptServerUpdate { Invoke-PowerShellZipInstall -ZipPath 'C:\Program Files\a.zip' -ExpectedHash AB -DestinationPath 'C:\Program Files\PowerShell\7\' -InstallLogPath 'C:\x y\l.log' }
      [regex]::Match($global:HelperArguments, '-File "([^"]+Install-PowerShellZip\.ps1)" ').Groups[1].Value | Should -Exist
      $global:HelperArguments | Should -BeLike "*-ParentProcessId $PID -ZipPath ""C:\Program Files\a.zip"" -ExpectedHash AB -DestinationPath ""C:\Program Files\PowerShell\7"" -InstallLogPath ""C:\x y\l.log"""
    }
    finally { Remove-Variable HelperArguments -Scope Global -ErrorAction SilentlyContinue }
  }
  It 'contains only ASCII characters, because Windows PowerShell 5.1 runs it' {
    Get-Content (Join-Path $PSScriptRoot '../PowerShellScriptServerUpdate/Scripts/Install-PowerShellZip.ps1') -Raw | Should -Not -Match '[^\x00-\x7F]'
  }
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

Describe 'VS Code extensions' {
  It 'reports each updated extension with both versions' {
    InModuleScope PowerShellScriptServerUpdate {
      $folder = Join-Path $TestDrive 'code'
      New-Item (Join-Path $folder 'bin') -ItemType Directory -Force | Out-Null
      $cli = Join-Path $folder 'bin' 'code.cmd'
      $state = Join-Path $folder 'state'
      if ($IsWindows) {
        Set-Content $cli "@echo off`r`nif ""%1""==""--update-extensions"" (echo x> ""$state"" & exit /b 0)`r`nif exist ""$state"" (echo a.one@2.0.0) else (echo a.one@1.0.0)`r`necho b.two@1.0.0"
      }
      else {
        Set-Content $cli "#!/bin/sh`nif [ ""`$1"" = --update-extensions ]; then touch '$state'; exit 0; fi`n[ -e '$state' ] && echo a.one@2.0.0 || echo a.one@1.0.0`necho b.two@1.0.0"
        chmod +x $cli
      }
      $result = Update-VSCodeExtension -InstallPath $folder
      $result.Name | Should -Be 'a.one'
      $result.PreviousVersion, $result.Version | Should -Be '1.0.0', '2.0.0'
      (Update-VSCodeExtension -InstallPath $folder).Status | Should -Be 'UpToDate'
    }
  }
}

Describe 'Report' {
  BeforeAll {
    function New-Result($Component, $Name, $Status, $Old, $New, $Message) {
      InModuleScope PowerShellScriptServerUpdate -Parameters @{ a = @{ Component = $Component; Name = $Name; Status = $Status; PreviousVersion = $Old; Version = $New; Message = $Message } } { New-UpdateResult @a }
    }
  }
  It 'is not created when nothing changed' {
    $items = @((New-Result Git 'Git for Windows' UpToDate 1 1), (New-Result Modules ORCA Skipped))
    InModuleScope PowerShellScriptServerUpdate -Parameters @{ r = $items } { New-UpdateReport -Result $r } | Should -BeNullOrEmpty
    InModuleScope PowerShellScriptServerUpdate { New-UpdateReport -Result @() } | Should -BeNullOrEmpty
  }
  It 'lists versions, failures and the release notes in between' {
    Mock Invoke-RestMethod {
      @(
        @{ tag_name = 'v7.7.0'; body = 'too new' }
        @{ tag_name = 'v7.6.2'; body = "### Engine`n- Fix <b>two</b> ([#1](https://example.com/1))`n### SHA256 Hashes`n- secret" }
        @{ tag_name = 'v7.6.2-rc.1'; prerelease = $true; body = 'preview' }
        @{ tag_name = 'v7.6.1'; body = '- Fix one' }
        @{ tag_name = 'v7.6.0'; body = 'already installed' }
      ) | ForEach-Object { [pscustomobject]$_ }
    } -ModuleName PowerShellScriptServerUpdate
    $items = @(
      (New-Result PowerShell 'PowerShell 7' Updated 7.6.0 7.6.2)
      (New-Result Modules Microsoft.Graph.Users Updated 2.0.0 2.1.0)
      (New-Result Modules Microsoft.Graph.Groups Updated 2.0.0 2.1.0)
      (New-Result Modules ORCA Failed 1.0 2.0 'no <network>')
    )
    $report = InModuleScope PowerShellScriptServerUpdate -Parameters @{ r = $items } { New-UpdateReport -Result $r }
    $report.Subject | Should -BeLike '*: 2 updated, 1 failed'
    $report.Html | Should -Match '7\.6\.0</td>.*7\.6\.2</td>'
    $report.Html | Should -Match 'Fix two' # embedded HTML is removed
    $report.Html | Should -Match 'Fix one'
    $report.Html | Should -Match '2 modules'
    $report.Html | Should -Match 'no &lt;network&gt;'
    $report.Html | Should -Not -Match 'too new|already installed|preview|secret'
  }
  It 'is still created when the release notes cannot be loaded' {
    Mock Invoke-RestMethod { throw 'offline' } -ModuleName PowerShellScriptServerUpdate
    $items = @(New-Result PowerShell 'PowerShell 7' Updated 7.6.0 7.6.2)
    $report = InModuleScope PowerShellScriptServerUpdate -Parameters @{ r = $items } { New-UpdateReport -Result $r }
    $report.Html | Should -Match 'could not be loaded'
  }
  It 'takes the notes of gallery modules from every version in between, without repeats' {
    Mock Find-Module {
      if ($AllVersions -and ($MinimumVersion -or $MaximumVersion)) { throw 'The real command rejects this combination.' }
      @{ '1.0.0' = 'old'; '1.1.0' = 'same'; '1.2.0' = 'same'; '2.0.0' = 'new' }.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Version = $_.Key; ReleaseNotes = $_.Value } }
    } -ModuleName PowerShellScriptServerUpdate
    $notes = InModuleScope PowerShellScriptServerUpdate { Get-GalleryReleaseNote -Name ORCA -PreviousVersion 1.0.0 -Version 2.0.0 }
    $notes.Markdown | Should -Be 'new', 'same'
  }
  It 'compares Git versions' {
    InModuleScope PowerShellScriptServerUpdate {
      Test-VersionInRange 'v2.48.0.windows.2' '2.48.0.1' '2.48.0.2' | Should -BeTrue
      Test-VersionInRange 'v2.48.0.windows.1' '2.48.0.1' '2.48.0.2' | Should -BeFalse
      Test-VersionInRange 'v7.6.0' '7.6.0.0' '7.6.1' | Should -BeFalse
    }
  }
}

Describe 'Mail' {
  BeforeEach {
    Mock Assert-UpdateEnvironment -ModuleName PowerShellScriptServerUpdate
    Mock Send-SmtpReport -ModuleName PowerShellScriptServerUpdate
    Mock Invoke-RestMethod { @() } -ModuleName PowerShellScriptServerUpdate
    $script:arguments = @{
      Component = 'Git'; LogPath = Join-Path $TestDrive ([guid]::NewGuid()); DownloadPath = "$TestDrive/dl"; ModulePath = "$TestDrive/mod"; VSCodePath = "$TestDrive/code"
      MailTo = 'a@example.com'; MailFrom = 'b@example.com'; SmtpServer = 'mail.example.com'
    }
  }
  It 'is sent after an update and the report is saved' {
    Mock Update-GitForWindows { [pscustomobject]@{ Component = 'Git'; Name = 'Git for Windows'; Status = 'Updated'; PreviousVersion = '1.0.0.1'; Version = '2.0.0.1'; Message = '' } } -ModuleName PowerShellScriptServerUpdate
    (Update-ScriptServer @arguments).Status | Should -Be 'Updated'
    Should -Invoke Send-SmtpReport -ModuleName PowerShellScriptServerUpdate -Times 1 -Exactly -ParameterFilter { $Subject -like '*1 updated' -and $To -eq 'a@example.com' }
    Get-ChildItem $arguments.LogPath -Filter *.html | Should -HaveCount 1
  }
  It 'is not sent when everything is up to date' {
    Mock Update-GitForWindows { [pscustomobject]@{ Component = 'Git'; Name = 'Git for Windows'; Status = 'UpToDate' } } -ModuleName PowerShellScriptServerUpdate
    Update-ScriptServer @arguments | Out-Null
    Should -Invoke Send-SmtpReport -ModuleName PowerShellScriptServerUpdate -Times 0 -Exactly
  }
  It 'reports a failed mail without hiding the update results' {
    Mock Update-GitForWindows { [pscustomobject]@{ Component = 'Git'; Name = 'Git for Windows'; Status = 'Updated' } } -ModuleName PowerShellScriptServerUpdate
    Mock Send-SmtpReport { throw 'refused' } -ModuleName PowerShellScriptServerUpdate
    (Update-ScriptServer @arguments).Status | Should -Be 'Updated', 'Failed'
  }
  It 'rejects incomplete settings before updating: <case>' -ForEach @(
    @{ case = 'no sender'; change = { $args[0].Remove('MailFrom') } }
    @{ case = 'no transport'; change = { $args[0].Remove('SmtpServer') } }
    @{ case = 'no recipient'; change = { $args[0].Remove('MailTo') } }
    @{ case = 'two transports'; change = { $args[0].GraphTenantId = 'x' } }
  ) {
    Mock Update-GitForWindows -ModuleName PowerShellScriptServerUpdate
    & $change $arguments
    { Update-ScriptServer @arguments } | Should -Throw
    Should -Invoke Update-GitForWindows -ModuleName PowerShellScriptServerUpdate -Times 0 -Exactly
  }
  It 'delivers through a real SMTP conversation' {
    $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $server = Start-ThreadJob -ArgumentList $listener {
      param($listener)
      $client = $listener.AcceptTcpClient()
      $client.ReceiveTimeout = 10000
      $reader = [System.IO.StreamReader]::new($client.GetStream())
      $writer = [System.IO.StreamWriter]::new($client.GetStream())
      $writer.NewLine = "`r`n"
      $writer.AutoFlush = $true
      $writer.WriteLine('220 test')
      $data = $false
      while ($null -ne ($line = $reader.ReadLine())) {
        $line
        if ($data) { if ($line -eq '.') { $data = $false; $writer.WriteLine('250 ok') }; continue }
        if ($line -eq 'DATA') { $data = $true; $writer.WriteLine('354 go') }
        elseif ($line -eq 'QUIT') { $writer.WriteLine('221 bye'); break }
        else { $writer.WriteLine('250 ok') }
      }
      $client.Dispose()
    }
    try {
      # BeforeEach replaces Send-SmtpReport, so the real function is loaded again under another scope.
      . (Join-Path $PSScriptRoot '../PowerShellScriptServerUpdate/Private/Send-UpdateReport.ps1')
      & ${function:Send-SmtpReport} -To 'a@example.com', 'c@example.com' -From 'b@example.com' -Subject 'Test' -Html '<p>Grüße</p>' -Server '127.0.0.1' -Port $listener.LocalEndpoint.Port
      $lines = $server | Wait-Job -Timeout 20 | Receive-Job
    }
    finally {
      $listener.Stop()
      $server | Remove-Job -Force
    }
    @($lines -like 'RCPT TO:*').Count | Should -Be 2
    $lines | Should -Contain 'Subject: Test'
    $mail = $lines -join "`n"
    $mail | Should -Match 'text/html; charset=utf-8'
    $mail | Should -Match '<p>Gr=C3=BC=C3=9Fe</p>' # UTF-8, quoted-printable
  }
  It 'sends through Microsoft Graph with a correctly signed assertion' {
    $key = [System.Security.Cryptography.RSA]::Create(2048)
    $request = [System.Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=test', $key, 'SHA256', [System.Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $global:MailCertificate = $request.CreateSelfSigned([DateTimeOffset]::Now.AddDays(-1), [DateTimeOffset]::Now.AddDays(1))
    $global:MailCalls = [System.Collections.Generic.List[object]]::new()
    Mock Get-MailCertificate { $global:MailCertificate } -ModuleName PowerShellScriptServerUpdate
    Mock Invoke-RestMethod { $global:MailCalls.Add(@{ Uri = "$Uri"; Body = $Body; Headers = $Headers }); [pscustomobject]@{ access_token = 'TOKEN' } } -ModuleName PowerShellScriptServerUpdate
    try {
      InModuleScope PowerShellScriptServerUpdate { Send-GraphReport -To 'a@example.com' -From 'b@example.com' -Subject 'S' -Html '<p>ü</p>' -TenantId T -ClientId C -CertificateThumbprint X }
      $parts = $global:MailCalls[0].Body.client_assertion.Split('.')
      $decode = { param($t) [Convert]::FromBase64String($t.Replace('-', '+').Replace('_', '/').PadRight([math]::Ceiling($t.Length / 4) * 4, '=')) }
      $key.VerifyData([Text.Encoding]::ASCII.GetBytes("$($parts[0]).$($parts[1])"), (& $decode $parts[2]), 'SHA256', [System.Security.Cryptography.RSASignaturePadding]::Pss) | Should -BeTrue
      $global:MailCalls[1].Uri | Should -Be 'https://graph.microsoft.com/v1.0/users/b%40example.com/sendMail'
      $global:MailCalls[1].Headers.Authorization | Should -Be 'Bearer TOKEN'
      $mail = $global:MailCalls[1].Body | ConvertFrom-Json
      @($mail.message.toRecipients).Count | Should -Be 1
      $mail.message.body.content | Should -Be '<p>ü</p>'
    }
    finally { Remove-Variable MailCertificate, MailCalls -Scope Global }
  }
}
