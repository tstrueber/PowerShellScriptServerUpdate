function New-UpdateReport {
  # Builds the HTML report. Returns nothing when nothing was updated and nothing failed.
  param([Parameter(Mandatory)][AllowEmptyCollection()][psobject[]]$Result, [string]$TranscriptPath)

  $failed = @($Result | Where-Object Status -eq 'Failed')
  $changed = @(Group-GraphModule ($Result | Where-Object Status -in 'Updated', 'Installed', 'Started'))
  if ($changed.Count -eq 0 -and $failed.Count -eq 0) { return }
  $removed = @($Result | Where-Object Status -eq 'Removed')

  $computer = [System.Environment]::MachineName
  $subject = "${computer}: $($changed.Count) updated"
  if ($failed.Count -gt 0) { $subject += ", $($failed.Count) failed" }

  $cell = 'style="padding:6px 12px 6px 0;border-bottom:1px solid #ddd;text-align:left;vertical-align:top"'
  $html = [System.Text.StringBuilder]::new()
  $add = { param($text) [void]$html.AppendLine($text) }
  & $add '<!DOCTYPE html><html><head><meta charset="utf-8"></head><body style="font-family:Segoe UI,Arial,sans-serif;font-size:14px;color:#222;max-width:900px">'
  & $add "<h1 style=""font-size:20px"">Update report for $(ConvertTo-HtmlText $computer)</h1>"
  & $add "<p>$(Get-Date -Format 'yyyy-MM-dd HH:mm')</p>"

  if ($failed.Count -gt 0) {
    & $add '<h2 style="font-size:16px;color:#b00020">Failed</h2><ul>'
    foreach ($item in $failed) { & $add "<li><b>$(ConvertTo-HtmlText $item.Name)</b>: $(ConvertTo-HtmlText $item.Message)</li>" }
    & $add '</ul>'
  }

  if ($changed.Count -gt 0) {
    & $add "<h2 style=""font-size:16px"">Updated</h2><table style=""border-collapse:collapse""><tr><th $cell>Name</th><th $cell>Old version</th><th $cell>New version</th><th $cell>Note</th></tr>"
    foreach ($item in $changed) {
      $old = if ($item.PreviousVersion) { $item.PreviousVersion } else { 'not installed' }
      & $add "<tr><td $cell>$(ConvertTo-HtmlText $item.Name)</td><td $cell>$(ConvertTo-HtmlText $old)</td><td $cell>$(ConvertTo-HtmlText $item.Version)</td><td $cell>$(ConvertTo-HtmlText $item.Message)</td></tr>"
    }
    & $add '</table>'
  }
  if ($removed.Count -gt 0) { & $add "<p>Old or blocked module versions removed: $($removed.Count)</p>" }

  if ($changed.Count -gt 0) {
    & $add '<h2 style="font-size:16px">What changed</h2>'
    foreach ($item in $changed) {
      $change = Get-ChangeNote -Item $item
      & $add "<h3 style=""font-size:15px;margin-bottom:4px"">$(ConvertTo-HtmlText "$($item.Name) $($item.Version)")</h3>"
      & $add "<p style=""margin-top:0""><a href=""$(ConvertTo-HtmlText $change.Url)"">Release notes</a></p>"
      if ($change.Error) { & $add '<p>The release notes could not be loaded.</p>' }
      # Limit the size of the mail when many versions were skipped.
      foreach ($note in $change.Notes | Select-Object -First 10) {
        & $add "<p><b>$(ConvertTo-HtmlText $note.Version)</b></p>"
        & $add (ConvertTo-NoteHtml -Markdown $note.Markdown)
      }
      if ($change.Notes.Count -gt 10) { & $add "<p>$($change.Notes.Count - 10) older versions are not shown.</p>" }
    }
  }
  if ($TranscriptPath) { & $add "<p style=""color:#666"">Log: $(ConvertTo-HtmlText $TranscriptPath)</p>" }
  & $add '</body></html>'
  [pscustomobject]@{ Subject = $subject; Html = $html.ToString() }
}

function Group-GraphModule {
  # Microsoft Graph has dozens of sub-modules with the same version. They become one line in the report.
  param([psobject[]]$Item)
  $order = [ordered]@{}
  foreach ($entry in $Item) {
    if ($null -eq $entry) { continue }
    $family = if ($entry.Name -like 'Microsoft.Graph.Beta*') { 'Microsoft.Graph.Beta' } elseif ($entry.Name -like 'Microsoft.Graph*') { 'Microsoft.Graph' } else { $entry.Name }
    $key = "$family|$($entry.PreviousVersion)|$($entry.Version)|$($entry.Status)"
    if (-not $order.Contains($key)) { $order[$key] = [System.Collections.Generic.List[psobject]]::new() }
    $order[$key].Add($entry)
  }
  foreach ($group in $order.Values) {
    if ($group.Count -eq 1) { $group[0]; continue }
    $first = $group[0] | Select-Object -Property *
    $first.Name = if ($first.Name -like 'Microsoft.Graph.Beta*') { 'Microsoft.Graph.Beta' } else { 'Microsoft.Graph' }
    $first.Message = "$($group.Count) modules"
    $first
  }
}

function ConvertTo-HtmlText {
  param([string]$Text)
  return [System.Net.WebUtility]::HtmlEncode($Text)
}

function ConvertTo-NoteHtml {
  # Converts release notes to HTML. Hash lists, embedded HTML and images are left out and long texts are cut.
  param([string]$Markdown, [int]$MaxLines = 60)
  $text = $Markdown -replace '(?s)<!--.*?-->', '' -replace '</?(?!https?:)[a-zA-Z][^>]*>', '' -replace '!\[[^\]]*\]\([^)]*\)', ''
  $lines = [System.Collections.Generic.List[string]]::new()
  foreach ($line in $text -split '\r?\n') {
    if ($line -match '^#+\s*SHA-?256') { break }
    if ($line -match '[0-9a-fA-F]{64}' -or $line -match '^\s*Filename\s*\|' -or $line -match '^\s*[-: ]+\|[-:| ]+$') { continue }
    $lines.Add($line)
  }
  $shown = ($lines | Select-Object -First $MaxLines) -join "`n"
  if ([string]::IsNullOrWhiteSpace($shown)) { return '' }
  $html = (ConvertFrom-Markdown -InputObject $shown).Html
  # Headings inside the notes must not be larger than those of the report.
  $html = $html -replace '<h[1-6][^>]*>', '<p><b>' -replace '</h[1-6]>', '</b></p>'
  if ($lines.Count -gt $MaxLines) { $html += '<p><i>Shortened. The link above leads to the full text.</i></p>' }
  return $html
}
