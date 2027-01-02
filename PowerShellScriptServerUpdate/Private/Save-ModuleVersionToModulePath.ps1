function Save-ModuleVersionToModulePath {
  param(
    [Parameter(Mandatory = $true)]
    [string]$ModuleName,
    [Parameter(Mandatory = $true)]
    [version]$RequiredVersion,
    [Parameter(Mandatory = $true)]
    [string]$TempPath,
    [Parameter(Mandatory = $true)]
    [string]$TargetPath
  )

  if (Test-Path -Path $TempPath) {
    Get-ChildItem -Path $TempPath -Directory -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
  }
  else {
    New-Item -Path $TempPath -ItemType Directory -Force | Out-Null
  }

  # Save to a writable temp folder first to avoid permission issues with dependency folders in Program Files.
  Save-Module $ModuleName -Path $TempPath -RequiredVersion $RequiredVersion.ToString() -Force -Repository PSGallery -ErrorAction Stop -WarningAction Continue

  # Copy only the requested module folder/version into the global module path.
  $SavedModuleRoot = Join-Path -Path $TempPath -ChildPath $ModuleName
  if (-not (Test-Path -Path $SavedModuleRoot)) {
    throw "Saved module path was not found: $SavedModuleRoot"
  }

  $SavedVersions = Get-ChildItem -Path $SavedModuleRoot -Directory -ErrorAction Stop
  $TargetModuleRoot = Join-Path -Path $TargetPath -ChildPath $ModuleName
  if (-not (Test-Path -Path $TargetModuleRoot)) {
    New-Item -Path $TargetModuleRoot -ItemType Directory -Force | Out-Null
  }

  foreach ($VersionFolder in $SavedVersions) {
    $DestinationVersionPath = Join-Path -Path $TargetModuleRoot -ChildPath $VersionFolder.Name
    if (Test-Path -Path $DestinationVersionPath) {
      Remove-Item -Path $DestinationVersionPath -Recurse -Force -ErrorAction Stop
    }
    Copy-Item -Path $VersionFolder.FullName -Destination $TargetModuleRoot -Recurse -Force -ErrorAction Stop
    Write-Host "Copy from $($VersionFolder.FullName) to $DestinationVersionPath completed successfully." -ForegroundColor Green
  }

  Get-ChildItem -Path $TempPath -Directory -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
}
