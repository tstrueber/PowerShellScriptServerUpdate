function Save-FileDownload
{
  param(
    [Parameter(Mandatory)][string]$Url,
    [Parameter(Mandatory)][string]$Destination,
    [int]$MaxTries = 100,
    [int]$WaitTimeSeconds = 5,
    [System.Net.IWebProxy]$Proxy
  )
  # HttpClient is used instead of Invoke-WebRequest on purpose: Start-Transcript logs every
  # Invoke-WebRequest error as "TerminatingError" even when it is caught, which would flood the
  # log with errors of attempts that are simply retried.
  $timeoutSeconds = 60
  $counter = 1
  $success = $false
  $lastError = $null
  do {
    Write-Host "$(Get-Date -Format "HH:mm:ss") Attempt $counter / $MaxTries : downloading $Url"
    $handler = $null
    $client = $null
    $response = $null
    $stream = $null
    $fileStream = $null
    try {
      $handler = [System.Net.Http.HttpClientHandler]::new()
      if ($Proxy) {
        $handler.Proxy = $Proxy
        $handler.UseProxy = $true
      }
      $client = [System.Net.Http.HttpClient]::new($handler)
      $client.Timeout = [System.Threading.Timeout]::InfiniteTimeSpan

      # Connect / response header timeout
      $cts = [System.Threading.CancellationTokenSource]::new()
      $cts.CancelAfter([TimeSpan]::FromSeconds($timeoutSeconds))
      $response = $client.GetAsync($Url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead, $cts.Token).GetAwaiter().GetResult()
      $cts.Dispose()

      if (-not $response.IsSuccessStatusCode) {
        $lastError = "HTTP status $([int]$response.StatusCode) ($($response.ReasonPhrase))"
      }
      else {
        $stream = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
        $fileStream = [System.IO.File]::Create($Destination)
        $buffer = [byte[]]::new(81920)
        do {
          # Stall timeout: abort when no data is received for $timeoutSeconds seconds
          $cts = [System.Threading.CancellationTokenSource]::new()
          $cts.CancelAfter([TimeSpan]::FromSeconds($timeoutSeconds))
          $read = $stream.ReadAsync($buffer, 0, $buffer.Length, $cts.Token).GetAwaiter().GetResult()
          $cts.Dispose()
          if ($read -gt 0) { $fileStream.Write($buffer, 0, $read) }
        }
        while ($read -gt 0)
        $fileStream.Dispose()
        $fileStream = $null

        if (-not (Test-Path -Path $Destination) -or (Get-Item -Path $Destination).Length -eq 0) {
          $lastError = "The downloaded file is missing or empty: $Destination"
        }
        else {
          $success = $true
          Write-Host "Download completed successfully: $Destination" -ForegroundColor Green
        }
      }
    }
    catch [System.OperationCanceledException] {
      $lastError = "Timeout: no response from the server within $timeoutSeconds seconds."
    }
    catch {
      $lastError = if ($PSItem.Exception.InnerException) { $PSItem.Exception.InnerException.Message } else { $PSItem.Exception.Message }
    }
    finally {
      if ($fileStream) { $fileStream.Dispose() }
      if ($stream) { $stream.Dispose() }
      if ($response) { $response.Dispose() }
      if ($client) { $client.Dispose() }
      elseif ($handler) { $handler.Dispose() }
    }

    if (-not $success) {
      if (Test-Path -Path $Destination) {
        Remove-Item -Path $Destination -Force -ErrorAction SilentlyContinue
      }
      # Errors of intermediate attempts are not shown; only the last one when giving up.
      if ($counter -lt $MaxTries) {
        Start-Sleep -Seconds $WaitTimeSeconds
      }
      else {
        Write-Host "$(Get-Date -Format "HH:mm:ss") Download failed! Error: $lastError" -ForegroundColor Red
        Write-Host "Maximum number of attempts reached, giving up!" -ForegroundColor Red
      }
    }
    $counter++
  }
  while (-not $success -and $counter -le $MaxTries)
  return $success
}
