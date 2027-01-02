function Test-PowerShellUpdate {
  <#
  .SYNOPSIS
  Checks whether this session runs at least the expected PowerShell version.

  .DESCRIPTION
  Run this in a new session after a PowerShell update to confirm that it worked. Only major, minor and patch
  version are compared, preview suffixes are ignored.

  .PARAMETER ExpectedVersion
  The version that should be installed, for example 7.6.1.

  .EXAMPLE
  Test-PowerShellUpdate -ExpectedVersion 7.6.1

  .OUTPUTS
  System.Boolean
  #>
  [CmdletBinding()]
  [OutputType([bool])]
  param(
    [Parameter(Mandatory, Position = 0)][string]$ExpectedVersion
  )
  [version]$expected = $null
  if (-not [version]::TryParse(($ExpectedVersion -replace '-.*$', ''), [ref]$expected)) {
    throw "'$ExpectedVersion' is not a valid version."
  }
  $current = $PSVersionTable.PSVersion
  return [version]::new($current.Major, $current.Minor, $current.Patch) -ge $expected
}
