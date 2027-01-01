function Get-BlockedVersionsForModule {
  param(
    [string]$ModuleName,
    [hashtable]$BlockedVersionMap
  )

  $blocked = @()

  if ($BlockedVersionMap.ContainsKey("*")) {
    $blocked += @($BlockedVersionMap["*"])
  }
  if ($BlockedVersionMap.ContainsKey($ModuleName)) {
    $blocked += @($BlockedVersionMap[$ModuleName])
  }

  return @(
    $blocked |
    ForEach-Object { $_.ToString().Trim() } |
    Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
    Sort-Object -Unique
  )
}
