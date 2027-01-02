function New-UpdateResult {
  param(
    [Parameter(Mandatory)][ValidateSet('PowerShell', 'Modules', 'VSCode', 'Git', 'Report')][string]$Component,
    [Parameter(Mandatory)][string]$Name,
    [Parameter(Mandatory)][ValidateSet('Installed', 'Updated', 'UpToDate', 'Removed', 'Started', 'Skipped', 'Failed', 'WhatIf')][string]$Status,
    [string]$PreviousVersion,
    [string]$Version,
    [string]$Message
  )
  [pscustomobject]@{
    PSTypeName      = 'PowerShellScriptServerUpdate.Result'
    Component       = $Component
    Name            = $Name
    Status          = $Status
    PreviousVersion = $PreviousVersion
    Version         = $Version
    Message         = $Message
  }
}

filter Add-ResultToList {
  # Collects the results for the report and passes them on at once.
  param([System.Collections.Generic.List[psobject]]$List)
  if ($null -ne $_) {
    $List.Add($_)
    $_
  }
}
