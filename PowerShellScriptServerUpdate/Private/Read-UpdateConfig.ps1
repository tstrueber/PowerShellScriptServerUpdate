function Read-UpdateConfig {
  # Reads config.json and returns its settings as a hashtable for splatting. The keys are the parameter names of
  # Update-ScriptServer. Empty and null values count as not set, so that the default applies.
  param([string]$Path, [string[]]$AllowedName)
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "The configuration file $Path was not found." }
  try { $config = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop }
  catch { throw "The configuration file $Path is not valid JSON. Write backslashes in paths twice, as in C:\\Logs. $PSItem" }
  if ($config -isnot [System.Management.Automation.PSCustomObject]) { throw "The configuration file $Path must contain one JSON object." }

  $settings = @{}
  foreach ($property in $config.PSObject.Properties) {
    $name = $property.Name
    $value = $property.Value
    if ($AllowedName -notcontains $name) {
      throw "Unknown setting '$name' in $Path. Possible settings: $(($AllowedName | Sort-Object) -join ', ')."
    }
    if ($null -eq $value -or ($value -is [string] -and -not $value.Trim())) { continue }
    # "C:\temp" is valid JSON, but contains a tab instead of a backslash.
    if (@($value) -match '[\x00-\x1f]') { throw "The setting '$name' in $Path contains a control character. Write backslashes in paths twice, as in C:\\Logs." }

    if ($name -eq 'BlockedVersion') { $value = ConvertTo-BlockedVersionMap -Value $value -Path $Path }
    elseif ($name -eq 'SmtpCredential') { $value = Import-SmtpCredential -Value $value -Path $Path }
    elseif ($name -like '*Path') { $value = [Environment]::ExpandEnvironmentVariables($value) }
    $settings[$name] = $value
  }
  return $settings
}

function ConvertTo-BlockedVersionMap {
  param($Value, [string]$Path)
  $hint = "The setting 'BlockedVersion' in $Path must look like this: { `"ExchangeOnlineManagement`": [`"3.10.0`"] }."
  if ($Value -isnot [System.Management.Automation.PSCustomObject]) { throw $hint }
  $map = @{}
  foreach ($entry in $Value.PSObject.Properties) {
    # Without quotes, JSON reads 3.10 as the number 3.1.
    if (@($entry.Value | Where-Object { $_ -isnot [string] }).Count -gt 0) { throw "$hint Put the versions in quotes." }
    $map[$entry.Name] = @($entry.Value)
  }
  return $map
}

function Import-SmtpCredential {
  # The configuration only names a file written by Export-Clixml. Windows encrypts the password in it.
  param($Value, [string]$Path)
  if ($Value -isnot [string]) { throw "The setting 'SmtpCredential' in $Path must be the path of a file created with Get-Credential | Export-Clixml. Do not store passwords in the configuration." }
  $file = [Environment]::ExpandEnvironmentVariables($Value)
  try { $credential = Import-Clixml -LiteralPath $file -ErrorAction Stop }
  catch { throw "The SMTP credentials in $file cannot be read. Only the account that created the file can read it, and only on the same computer. $PSItem" }
  if ($credential -isnot [pscredential]) { throw "The file $file contains no credentials. Create it with Get-Credential | Export-Clixml." }
  return $credential
}
