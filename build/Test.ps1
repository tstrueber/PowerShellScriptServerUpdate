# Runs the script analyzer and the tests. Needs the modules Pester 5 and PSScriptAnalyzer.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$findings = Invoke-ScriptAnalyzer -Path "$root/PowerShellScriptServerUpdate" -Recurse -Settings "$root/PSScriptAnalyzerSettings.psd1"
$findings | Format-Table Severity, RuleName, ScriptName, Line, Message -AutoSize -Wrap | Out-Host
Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99
$result = Invoke-Pester -Path "$root/tests" -ExcludeTagFilter Online -PassThru -Output Detailed

if ($findings) { throw "$(@($findings).Count) analyzer findings." }
if ($result.Result -ne 'Passed') { throw "$($result.FailedCount) tests failed." }
