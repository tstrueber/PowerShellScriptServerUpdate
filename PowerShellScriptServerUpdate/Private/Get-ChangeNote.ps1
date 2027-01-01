function Get-ChangeNote {
  # Looks up what changed between two versions of an updated item. Returns Url and Notes (Version, Markdown), newest
  # first. Never throws: a report without release notes is better than no report.
  param([Parameter(Mandatory)][psobject]$Item)

  $gitHub = @{
    'PowerShell 7'       = 'PowerShell/PowerShell'
    'Git for Windows'    = 'git-for-windows/git'
    'Visual Studio Code' = 'microsoft/vscode'
  }
  $repository = $gitHub[$Item.Name]
  if (-not $repository -and $Item.Name -like 'Microsoft.Graph*') { $repository = 'microsoftgraph/msgraph-sdk-powershell' }

  $url = if ($Item.Name -eq 'Visual Studio Code' -and $Item.Version -match '^(\d+)\.(\d+)') {
    "https://code.visualstudio.com/updates/v$($Matches[1])_$($Matches[2])"
  }
  elseif ($repository) { "https://github.com/$repository/releases" }
  elseif ($Item.Component -eq 'VSCode') { "https://marketplace.visualstudio.com/items/$($Item.Name)/changelog" }
  else { "https://www.powershellgallery.com/packages/$($Item.Name)/$($Item.Version)" }

  $notes = @()
  $problem = $null
  try {
    if ($Item.PreviousVersion -and $Item.Version) {
      if ($repository) {
        $notes = @(Get-GitHubReleaseNote -Repository $repository -PreviousVersion $Item.PreviousVersion -Version $Item.Version)
      }
      elseif ($Item.Component -eq 'Modules') {
        $notes = @(Get-GalleryReleaseNote -Name $Item.Name -PreviousVersion $Item.PreviousVersion -Version $Item.Version)
      }
    }
  }
  catch {
    $problem = "$PSItem"
    Write-Host "Could not read the release notes of $($Item.Name). Error: $PSItem" -ForegroundColor Yellow
  }
  [pscustomobject]@{ Url = $url; Notes = $notes; Error = $problem }
}

function ConvertTo-ComparableVersion {
  # "v7.6.1", "7.6.1.0" and "v2.48.0.windows.1" become four-part versions. Previews and other text return nothing.
  param([string]$Text)
  $clean = $Text.Trim() -replace '^v', '' -replace '\.windows\.', '.'
  if ($clean -notmatch '^\d+(\.\d+){1,3}$') { return $null }
  $parts = @($clean.Split('.')) + '0', '0'
  return [version]($parts[0..3] -join '.')
}

function Test-VersionInRange {
  # True for versions after $PreviousVersion, up to and including $Version.
  param([string]$Candidate, [string]$PreviousVersion, [string]$Version)
  $value = ConvertTo-ComparableVersion $Candidate
  $from = ConvertTo-ComparableVersion $PreviousVersion
  $to = ConvertTo-ComparableVersion $Version
  return $null -ne $value -and $null -ne $from -and $null -ne $to -and $value -gt $from -and $value -le $to
}

function Get-GitHubReleaseNote {
  param([string]$Repository, [string]$PreviousVersion, [string]$Version)
  $releases = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repository/releases?per_page=100" -TimeoutSec 60 -ErrorAction Stop
  # GitHub sorts by date, which mixes releases of parallel version lines.
  foreach ($release in $releases | Sort-Object { ConvertTo-ComparableVersion $_.tag_name } -Descending) {
    if ($release.draft -or $release.prerelease) { continue }
    if (Test-VersionInRange -Candidate $release.tag_name -PreviousVersion $PreviousVersion -Version $Version) {
      [pscustomobject]@{ Version = $release.tag_name -replace '^v', ''; Markdown = [string]$release.body }
    }
  }
}

function Get-GalleryReleaseNote {
  param([string]$Name, [string]$PreviousVersion, [string]$Version)
  $seen = [System.Collections.Generic.HashSet[string]]::new()
  # -AllVersions cannot be combined with -MinimumVersion or -MaximumVersion.
  $releases = Find-Module -Name $Name -Repository PSGallery -AllVersions -ErrorAction Stop
  foreach ($release in $releases | Sort-Object { ConvertTo-ComparableVersion $_.Version } -Descending) {
    if (-not (Test-VersionInRange -Candidate $release.Version -PreviousVersion $PreviousVersion -Version $Version)) { continue }
    # Many modules repeat the same text in every version.
    $text = ([string]$release.ReleaseNotes).Trim()
    if ($text -and $seen.Add($text)) {
      [pscustomobject]@{ Version = [string]$release.Version; Markdown = $text }
    }
  }
}
