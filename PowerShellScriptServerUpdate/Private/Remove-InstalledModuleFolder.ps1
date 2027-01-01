function Remove-InstalledModuleFolder {
  [CmdletBinding(SupportsShouldProcess)]
  param(
    [Parameter(Mandatory = $true)]
    [string]$ModuleName,
    [Parameter(Mandatory = $true)]
    [version]$ModuleVersion,
    [Parameter(Mandatory = $true)]
    [string]$ModuleBasePath,
    [Parameter(Mandatory = $true)]
    [string]$AllowedRootPath
  )

  # Module versions are removed by deleting the corresponding version folder.
  # This is intentional because modules are deployed via Save-Module.
  # Only folders below the managed module path are touched. Modules shipped with PowerShell ($PSHOME\Modules),
  # Windows PowerShell or user scope modules are never deleted.
  $normalizedBase = [System.IO.Path]::GetFullPath($ModuleBasePath).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
  $normalizedRoot = [System.IO.Path]::GetFullPath($AllowedRootPath).TrimEnd('\', '/') + [System.IO.Path]::DirectorySeparatorChar
  if (-not $normalizedBase.StartsWith($normalizedRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
    Write-Host ("Skipping {0} {1}: {2} is outside the managed module path {3}." -f $ModuleName, $ModuleVersion, $ModuleBasePath, $AllowedRootPath) -ForegroundColor Yellow
    return $false
  }

  if (-not (Test-Path -Path $ModuleBasePath)) {
    Write-Host "Folder $ModuleBasePath does not exist." -ForegroundColor Yellow
    return $false
  }

  if (-not $PSCmdlet.ShouldProcess($ModuleBasePath, "Remove module $ModuleName $ModuleVersion")) {
    return $false
  }

  try {
    Remove-Item -Path $ModuleBasePath -Recurse -Force -WarningAction Continue -ErrorAction Stop
    Write-Host ("Folder {0} (module {1} {2}) was removed successfully." -f $ModuleBasePath, $ModuleName, $ModuleVersion) -ForegroundColor Green
    return $true
  }
  catch {
    Write-Host "Failed to remove folder $ModuleBasePath - Error: $psitem" -ForegroundColor Red
    return $false
  }
}
