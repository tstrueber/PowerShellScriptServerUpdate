# Based on UpdateOffice365PowerShellModules.PS1 from the "Office 365 for IT Pros" repository (MIT license):
# https://github.com/12Knocksinna/Office365itpros/blob/master/UpdateOffice365PowerShellModules.PS1

function Update-GalleryModule {
  [CmdletBinding(SupportsShouldProcess)]
  param(
    [Parameter(Mandatory)][string[]]$ModuleName,
    [Parameter(Mandatory)][hashtable]$BlockedVersion,
    [Parameter(Mandatory)][string]$ModulePath,
    [Parameter(Mandatory)][string]$TempPath,
    [switch]$InstallMissing
  )

  Write-Host ("Starting up and preparing to process these modules: {0}" -f ($ModuleName -join ", ")) -ForegroundColor Yellow

  # Trust the PowerShell Gallery for this run only. The previous setting is restored at the end.
  $previousPolicy = (Get-PSRepository -Name PSGallery -ErrorAction Stop).InstallationPolicy
  $changePolicy = $previousPolicy -ne 'Trusted' -and -not $WhatIfPreference
  if ($changePolicy) {
    Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
  }

  try {
    $modulesToCheck = @(Resolve-ModuleList -ModuleName $ModuleName -ModulePath $ModulePath -InstallMissing:$InstallMissing)
    Write-Host ("{0} modules (including Microsoft Graph sub-modules) will be checked." -f $modulesToCheck.Count) -ForegroundColor Yellow

    Write-Host ""
    Write-Host "######### Check and update all modules to make sure that we're at the latest version" -ForegroundColor Cyan
    foreach ($module in $modulesToCheck) {
      if (-not $module.Process) {
        if ($module.Listed) {
          Write-Host "$($module.Name) is not installed. Skipping it."
          New-UpdateResult -Component Modules -Name $module.Name -Status Skipped -Message 'Not installed. Use -InstallMissing to install it.'
        }
        continue
      }
      $blocked = @(Get-BlockedVersionsForModule -ModuleName $module.Name -BlockedVersionMap $BlockedVersion)
      Update-SingleGalleryModule -ModuleName $module.Name -BlockedVersions $blocked -ModulePath $ModulePath -TempPath $TempPath
    }

    Write-Host ""
    Write-Host "############ Check and remove older versions of the modules from the System..." -ForegroundColor Cyan
    # Get-InstalledModule only lists modules installed via Install-Module. Modules here are deployed via
    # Save-Module, so the Graph sub-modules are discovered via Get-Module -ListAvailable instead.
    $graphModules = @()
    if ($modulesToCheck.Name -like 'Microsoft.Graph*') {
      $graphModules = @(Get-Module -Name "Microsoft.Graph*" -ListAvailable -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name -Unique)
    }
    foreach ($name in (@($modulesToCheck.Name) + $graphModules | Sort-Object -Unique)) {
      $blocked = @(Get-BlockedVersionsForModule -ModuleName $name -BlockedVersionMap $BlockedVersion)
      Remove-OldModuleVersion -ModuleName $name -BlockedVersions $blocked -ModulePath $ModulePath
    }
  }
  finally {
    if ($changePolicy) {
      Set-PSRepository -Name PSGallery -InstallationPolicy $previousPolicy
    }
  }
}

function Resolve-ModuleList {
  # Returns the modules to check. Process is false for modules that are not installed and must not be installed.
  # The Microsoft Graph meta modules are expanded into their sub-modules. The sub-modules come before their meta
  # module, so each of them is checked and updated individually.
  param([string[]]$ModuleName, [string]$ModulePath, [switch]$InstallMissing)
  $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

  foreach ($name in $ModuleName) {
    $process = $InstallMissing -or (Test-ModuleInstalled -Name $name)
    if ($name -in 'Microsoft.Graph', 'Microsoft.Graph.Beta') {
      $localSubModules = @(Get-Module -Name "$name.*" -ListAvailable -ErrorAction SilentlyContinue | Where-Object { $name -ne 'Microsoft.Graph' -or $_.Name -notlike 'Microsoft.Graph.Beta*' })
      if ($process -or $localSubModules.Count -gt 0) {
        Write-Host "Resolving sub-modules of $name..."
        foreach ($subModule in (Get-GraphSubModuleNames -MetaModuleName $name -ManagedModulePath $ModulePath)) {
          if (-not $seen.Add($subModule)) { continue }
          # An installed meta module needs all sub-modules, including those that are new in the latest version.
          [pscustomobject]@{ Name = $subModule; Process = $process -or $localSubModules.Name -contains $subModule; Listed = $false }
        }
      }
    }
    if ($seen.Add($name)) { [pscustomobject]@{ Name = $name; Process = $process; Listed = $true } }
  }
}

function Test-ModuleInstalled {
  param([string]$Name)
  return [bool](Get-Module -Name $Name -ListAvailable -ErrorAction SilentlyContinue)
}

function Update-SingleGalleryModule {
  [CmdletBinding(SupportsShouldProcess)]
  param([string]$ModuleName, [string[]]$BlockedVersions, [string]$ModulePath, [string]$TempPath)

  Write-Host ("Checking module {0}" -f $ModuleName)
  if ($BlockedVersions.Count -gt 0) {
    Write-Host ("Blocked versions for {0}: {1}" -f $ModuleName, ($BlockedVersions -join ", ")) -ForegroundColor Yellow
  }

  try {
    $targetVersion = Get-PreferredGalleryVersion -ModuleName $ModuleName -BlockedVersions $BlockedVersions
  }
  catch {
    Write-Host "Could not read module versions from PSGallery for $ModuleName - Error: $PSItem" -ForegroundColor Red
    return New-UpdateResult -Component Modules -Name $ModuleName -Status Failed -Message "Could not read versions from PSGallery: $PSItem"
  }
  if ($null -eq $targetVersion) {
    Write-Host "No installable version found for module $ModuleName (all versions are blocked)." -ForegroundColor Red
    return New-UpdateResult -Component Modules -Name $ModuleName -Status Failed -Message 'No installable version found, all versions are blocked.'
  }
  Write-Host ("Preferred (allowed) PSGallery version of {0} is {1}" -f $ModuleName, $targetVersion)

  # Remove blocked versions immediately if they are already installed
  foreach ($entry in @(Get-Module -Name $ModuleName -ListAvailable -ErrorAction SilentlyContinue)) {
    if ($BlockedVersions -contains $entry.Version.ToString()) {
      Write-Host ("Blocked version detected for {0}: {1}. Removing {2}" -f $ModuleName, $entry.Version, $entry.ModuleBase) -ForegroundColor Yellow
      if (Remove-InstalledModuleFolder -ModuleName $ModuleName -ModuleVersion $entry.Version -ModuleBasePath $entry.ModuleBase -AllowedRootPath $ModulePath) {
        New-UpdateResult -Component Modules -Name $ModuleName -Status Removed -PreviousVersion $entry.Version -Message 'Blocked version removed.'
      }
    }
  }

  # Re-read the installed versions after the cleanup above
  $installed = Get-Module -Name $ModuleName -ListAvailable -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
  $installedVersion = if ($installed) { $installed.Version } else { $null }

  if ($installed -and $installedVersion -eq $targetVersion) {
    Write-Host "Latest allowed version of $ModuleName is installed on this PC - no need to update"
    Write-Host "Module Path = $($installed.Path)"
    return New-UpdateResult -Component Modules -Name $ModuleName -Status UpToDate -PreviousVersion $installedVersion -Version $installedVersion
  }
  if ($installed -and $installedVersion -gt $targetVersion) {
    Write-Host ("Installed version {0} of {1} is newer than preferred PSGallery version {2}. Skipping downgrade." -f $installedVersion, $ModuleName, $targetVersion) -ForegroundColor Yellow
    return New-UpdateResult -Component Modules -Name $ModuleName -Status Skipped -PreviousVersion $installedVersion -Version $installedVersion -Message "Newer than the preferred version $targetVersion, no downgrade."
  }

  if (-not $PSCmdlet.ShouldProcess("$ModuleName $targetVersion", "Save module to $ModulePath")) {
    return New-UpdateResult -Component Modules -Name $ModuleName -Status WhatIf -PreviousVersion $installedVersion -Version $targetVersion
  }
  try {
    Write-Host ("Installing module {0} version {1} (installed: {2})..." -f $ModuleName, $targetVersion, $(if ($installed) { $installedVersion } else { 'none' })) -ForegroundColor Yellow
    Save-ModuleVersionToModulePath -ModuleName $ModuleName -RequiredVersion $targetVersion -TempPath $TempPath -TargetPath $ModulePath
    $status = if ($installed) { 'Updated' } else { 'Installed' }
    New-UpdateResult -Component Modules -Name $ModuleName -Status $status -PreviousVersion $installedVersion -Version $targetVersion
  }
  catch {
    Write-Host "Module installation failed for $ModuleName - Error: $PSItem" -ForegroundColor Red
    New-UpdateResult -Component Modules -Name $ModuleName -Status Failed -PreviousVersion $installedVersion -Version $targetVersion -Message "$PSItem"
  }
}

function Remove-OldModuleVersion {
  [CmdletBinding(SupportsShouldProcess)]
  param([string]$ModuleName, [string[]]$BlockedVersions, [string]$ModulePath)

  Write-Host "Checking for older versions of $ModuleName"
  # Only compare copies in the managed folder. A newer copy elsewhere, for example in the admin's own profile,
  # must not cause the copy that all other users need to be deleted.
  $allVersions = @(Get-Module -Name $ModuleName -ListAvailable -ErrorAction SilentlyContinue |
      Where-Object { Test-PathInside -Path $_.ModuleBase -Root $ModulePath } |
      Sort-Object Version -Descending)
  if ($allVersions.Count -eq 0) { return }

  $newestAllowed = $allVersions | Where-Object { $BlockedVersions -notcontains $_.Version.ToString() } | Select-Object -First 1
  if (-not $newestAllowed) {
    Write-Host ("No allowed installed version found for {0}. Only blocked versions are installed or no usable version exists." -f $ModuleName) -ForegroundColor Yellow
  }

  # Blocked versions are always removed, even when only one version is installed.
  # Non-blocked versions are reduced to the newest allowed version.
  foreach ($entry in $allVersions) {
    $isBlocked = $BlockedVersions -contains $entry.Version.ToString()
    $isOlder = $newestAllowed -and ($entry.Version -lt $newestAllowed.Version)
    if ($isBlocked -or $isOlder) {
      if (Remove-InstalledModuleFolder -ModuleName $ModuleName -ModuleVersion $entry.Version -ModuleBasePath $entry.ModuleBase -AllowedRootPath $ModulePath) {
        New-UpdateResult -Component Modules -Name $ModuleName -Status Removed -PreviousVersion $entry.Version -Message 'Old or blocked version removed.'
      }
    }
  }
}
