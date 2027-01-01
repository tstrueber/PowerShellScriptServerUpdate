function Get-GraphSubModuleNames {
  param(
    [Parameter(Mandatory = $true)]
    [string]$MetaModuleName,
    [Parameter(Mandatory = $true)]
    [string]$ManagedModulePath
  )

  # The meta modules Microsoft.Graph and Microsoft.Graph.Beta only reference their sub-modules as dependencies.
  # Save-ModuleVersionToModulePath copies only the requested module folder, so every sub-module has to be
  # checked and updated on its own. Otherwise e.g. Microsoft.Graph can be current while
  # Microsoft.Graph.Applications is still outdated.
  $names = [System.Collections.Generic.List[string]]::new()
  $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

  try {
    $metaGalleryModule = Find-Module -Name $MetaModuleName -Repository PSGallery -ErrorAction Stop | Select-Object -First 1
    foreach ($dependency in $metaGalleryModule.Dependencies) {
      $dependencyName = [string]$dependency.Name
      if (-not [string]::IsNullOrWhiteSpace($dependencyName) -and $seen.Add($dependencyName)) {
        $names.Add($dependencyName)
      }
    }
    Write-Host ("{0} references {1} sub-modules in PSGallery." -f $MetaModuleName, $names.Count)
  }
  catch {
    Write-Host "Could not read the sub-modules of $MetaModuleName from PSGallery - Error: $PSItem" -ForegroundColor Red
  }

  # Additionally include locally installed sub-modules in the managed module path that are not (or no longer)
  # referenced by the meta module. Microsoft.Graph.Beta.* is excluded when processing Microsoft.Graph.
  $normalizedRoot = [System.IO.Path]::GetFullPath($ManagedModulePath).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
  $localModules = Get-Module -Name "$MetaModuleName.*" -ListAvailable -ErrorAction SilentlyContinue |
    Where-Object {
      ($MetaModuleName -ne 'Microsoft.Graph' -or $_.Name -notlike 'Microsoft.Graph.Beta*') -and
      ([System.IO.Path]::GetFullPath($_.ModuleBase).StartsWith($normalizedRoot, [System.StringComparison]::OrdinalIgnoreCase))
    }
  foreach ($localModule in $localModules) {
    if ($seen.Add($localModule.Name)) {
      $names.Add($localModule.Name)
    }
  }

  # Microsoft.Graph.Authentication is the base of all sub-modules, so process it first.
  $authentication = @($names | Where-Object { $_ -eq 'Microsoft.Graph.Authentication' })
  $others = @($names | Where-Object { $_ -ne 'Microsoft.Graph.Authentication' } | Sort-Object)
  return @($authentication + $others)
}
