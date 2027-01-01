function Get-GitHubVersion {
  param(
    [Parameter(Mandatory)][string]$Url,
    [System.Net.IWebProxy]$Proxy,
    [int]$MaxTries = 15,
    [int]$WaitTimeSeconds = 60
  )
  $counter = 1
  do {
    Write-Host "Retrieving version from GitHub - attempt $counter / $maxtries"
    try {
      $request = [System.Net.WebRequest]::Create($url)
      if ($Proxy) {
        $request.Proxy = $Proxy
      }
      $response = $request.GetResponse()
      $realTagUrl = $response.ResponseUri.OriginalString
      $response.Close()
      $GitHubversion = $realTagUrl.split('/')[-1].Trim('v')
      Write-Host "Successfully retrieved version from GitHub: $GitHubversion"
      return $GitHubversion
    }
    catch {
      Write-Host "$(get-date -Format "HH:mm:ss") Failed to retrieve GitHub version! Error: $psitem" -ForegroundColor Red
      if ($counter -lt $maxtries) {
        Write-Host "Waiting $waittimeseconds seconds before the next attempt." -ForegroundColor Red
        Start-Sleep -Seconds $waittimeseconds
      }
      else {
        Write-Host "Maximum number of attempts reached, giving up!" -ForegroundColor Red
      }
    }
    $counter++
  }
  while ($counter -le $maxtries)
  return $null
}
