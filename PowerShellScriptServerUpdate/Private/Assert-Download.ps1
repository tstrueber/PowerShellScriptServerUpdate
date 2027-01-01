function Assert-InstallerSignature {
  # Throws unless the file has a valid Authenticode signature of exactly this publisher.
  param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Publisher)
  $signature = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
  if ([string]$signature.Status -ne 'Valid') {
    throw "The signature of $Path is not valid ($($signature.Status)). The file was not run."
  }
  $signer = $signature.SignerCertificate.GetNameInfo([System.Security.Cryptography.X509Certificates.X509NameType]::SimpleName, $false)
  if ($signer -cne $Publisher) {
    throw "$Path is signed by '$signer' instead of '$Publisher'. The file was not run."
  }
  Write-Host "Signature verified: $signer" -ForegroundColor Green
}

function Get-PublishedHash {
  # Reads the SHA256 hash of a file from a hash list with lines like "<hash> *<file name>".
  param([Parameter(Mandatory)][string]$HashListPath, [Parameter(Mandatory)][string]$FileName)
  foreach ($line in Get-Content -LiteralPath $HashListPath -ErrorAction Stop) {
    if ($line -match '^\s*(?<hash>[0-9a-f]{64})\s+\*?(?<name>\S+)\s*$' -and $Matches.name -eq $FileName) {
      return $Matches.hash.ToUpperInvariant()
    }
  }
  throw "No published SHA256 hash found for $FileName."
}

function Assert-FileHash {
  param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$ExpectedHash)
  $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash
  if ($actual -ne $ExpectedHash) {
    throw "The SHA256 hash of $Path does not match the published hash. The file was not used."
  }
  Write-Host "SHA256 hash verified: $actual" -ForegroundColor Green
}
