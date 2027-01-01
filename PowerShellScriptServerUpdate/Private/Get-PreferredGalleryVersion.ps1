function Get-PreferredGalleryVersion {
  param(
    [string]$ModuleName,
    [string[]]$BlockedVersions
  )

  # Without blocked versions only the latest stable version is needed. Querying all versions is considerably
  # slower, which matters with the large number of Microsoft Graph sub-modules.
  if ($BlockedVersions.Count -gt 0) {
    [array]$galleryVersions = Find-Module -Name $ModuleName -Repository PSGallery -AllVersions -ErrorAction Stop
  }
  else {
    [array]$galleryVersions = Find-Module -Name $ModuleName -Repository PSGallery -ErrorAction Stop
  }

  $sortableVersions = foreach ($candidate in $galleryVersions) {
    $candidateVersionString = $candidate.Version.ToString()
    [version]$candidateVersion = $null

    if (-not [version]::TryParse($candidateVersionString, [ref]$candidateVersion)) {
      Write-Host ("Skipping unparsable PSGallery version '{0}' for module {1}" -f $candidateVersionString, $ModuleName) -ForegroundColor Yellow
      continue
    }

    [pscustomobject]@{
      Version = $candidateVersion
      VersionString = $candidateVersionString
    }
  }

  $sortedVersions = $sortableVersions | Sort-Object Version -Descending

  foreach ($candidate in $sortedVersions) {
    if ($BlockedVersions -contains $candidate.VersionString) {
      continue
    }
    return $candidate.Version
  }

  return $null
}
