function Test-PathInside {
  # True when $Path is the folder $Root or lies below it.
  param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Root)
  $separator = [System.IO.Path]::DirectorySeparatorChar
  $normalizedPath = [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/') + $separator
  $normalizedRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/') + $separator
  return $normalizedPath.StartsWith($normalizedRoot, [System.StringComparison]::OrdinalIgnoreCase)
}
