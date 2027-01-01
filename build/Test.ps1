# Runs the script analyzer and the tests. Needs the modules Pester 5 and PSScriptAnalyzer.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$findings = Invoke-ScriptAnalyzer -Path "$root/PowerShellScriptServerUpdate" -Recurse -Settings "$root/PSScriptAnalyzerSettings.psd1"
$findings | Format-Table Severity, RuleName, ScriptName, Line, Message -AutoSize -Wrap | Out-Host
if ($findings) { throw "$(@($findings).Count) analyzer findings." }
Import-Module Pester -MinimumVersion 5.0 -MaximumVersion 5.99
Invoke-Pester -Path "$root/tests" -CI -Output Detailed
