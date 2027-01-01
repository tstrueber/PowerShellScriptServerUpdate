function Assert-MailSetting {
  # Checks the mail parameters before any update starts, so that a typo does not show up only at the end.
  param([string[]]$MailTo, [string]$MailFrom, [string]$SmtpServer, [string]$GraphTenantId, [string]$GraphClientId, [string]$GraphCertificateThumbprint)
  $graph = @($GraphTenantId, $GraphClientId, $GraphCertificateThumbprint | Where-Object { $_ })
  if (-not $MailTo) {
    if ($MailFrom -or $SmtpServer -or $graph.Count -gt 0) { throw 'Use -MailTo to name the recipients of the report.' }
    return
  }
  if (-not $MailFrom) { throw 'Use -MailFrom to name the sender of the report.' }
  if ($SmtpServer -and $graph.Count -gt 0) { throw 'Use either -SmtpServer or the -Graph parameters, not both.' }
  if ($SmtpServer) { return }
  if ($graph.Count -ne 3) { throw 'To send the report, use -SmtpServer, or all of -GraphTenantId, -GraphClientId and -GraphCertificateThumbprint.' }
  Get-MailCertificate -Thumbprint $GraphCertificateThumbprint | Out-Null
}

function Send-SmtpReport {
  param([string[]]$To, [string]$From, [string]$Subject, [string]$Html, [string]$Server, [int]$Port, [switch]$UseTls, [pscredential]$Credential)
  $message = [System.Net.Mail.MailMessage]::new()
  $client = [System.Net.Mail.SmtpClient]::new($Server, $Port)
  try {
    $message.From = $From
    foreach ($address in $To) { $message.To.Add($address) }
    $message.Subject = $Subject
    $message.Body = $Html
    $message.IsBodyHtml = $true
    $message.SubjectEncoding = $message.BodyEncoding = [System.Text.Encoding]::UTF8
    $client.EnableSsl = $UseTls
    if ($Credential) { $client.Credentials = $Credential.GetNetworkCredential() }
    $client.Send($message)
  }
  finally {
    $client.Dispose()
    $message.Dispose()
  }
}

function Send-GraphReport {
  # Uses the REST API directly. The Microsoft Graph modules may have been replaced a moment ago, and Connect-MgGraph
  # would end an existing connection of the session.
  param([string[]]$To, [string]$From, [string]$Subject, [string]$Html, [string]$TenantId, [string]$ClientId, [string]$CertificateThumbprint)
  $tokenUri = "https://login.microsoftonline.com/$TenantId/oauth2/v2.0/token"
  $certificate = Get-MailCertificate -Thumbprint $CertificateThumbprint
  $token = Invoke-RestMethod -Method Post -Uri $tokenUri -TimeoutSec 60 -ErrorAction Stop -Body @{
    client_id             = $ClientId
    scope                 = 'https://graph.microsoft.com/.default'
    grant_type            = 'client_credentials'
    client_assertion_type = 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer'
    client_assertion      = New-ClientAssertion -Certificate $certificate -ClientId $ClientId -Audience $tokenUri
  }
  $body = @{
    message         = @{
      subject      = $Subject
      body         = @{ contentType = 'HTML'; content = $Html }
      toRecipients = @($To | ForEach-Object { @{ emailAddress = @{ address = $_ } } })
    }
    saveToSentItems = $false
  } | ConvertTo-Json -Depth 6
  $uri = "https://graph.microsoft.com/v1.0/users/$([uri]::EscapeDataString($From))/sendMail"
  Invoke-RestMethod -Method Post -Uri $uri -Headers @{ Authorization = "Bearer $($token.access_token)" } -ContentType 'application/json; charset=utf-8' -Body $body -TimeoutSec 60 -ErrorAction Stop | Out-Null
}

function Get-MailCertificate {
  param([string]$Thumbprint)
  $clean = $Thumbprint -replace '[^0-9a-fA-F]', ''
  $certificate = Get-ChildItem -Path "Cert:\LocalMachine\My\$clean", "Cert:\CurrentUser\My\$clean" -ErrorAction SilentlyContinue | Where-Object HasPrivateKey | Select-Object -First 1
  if (-not $certificate) { throw "No certificate with a private key and the thumbprint $clean was found in the computer or user store." }
  return $certificate
}

function New-ClientAssertion {
  # Signed JWT that proves possession of the certificate to Microsoft Entra ID.
  param([System.Security.Cryptography.X509Certificates.X509Certificate2]$Certificate, [string]$ClientId, [string]$Audience)
  $encode = { param([byte[]]$Bytes) [Convert]::ToBase64String($Bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_') }
  $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  $header = @{ alg = 'PS256'; typ = 'JWT'; x5t = & $encode $Certificate.GetCertHash(); 'x5t#S256' = & $encode $Certificate.GetCertHash('SHA256') } | ConvertTo-Json -Compress
  $payload = @{ aud = $Audience; iss = $ClientId; sub = $ClientId; jti = [guid]::NewGuid().ToString(); nbf = $now - 60; exp = $now + 540 } | ConvertTo-Json -Compress
  $content = "$(& $encode ([Text.Encoding]::UTF8.GetBytes($header))).$(& $encode ([Text.Encoding]::UTF8.GetBytes($payload)))"
  $key = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($Certificate)
  if (-not $key) { throw 'The certificate has no RSA private key.' }
  try {
    $signature = $key.SignData([Text.Encoding]::ASCII.GetBytes($content), [System.Security.Cryptography.HashAlgorithmName]::SHA256, [System.Security.Cryptography.RSASignaturePadding]::Pss)
  }
  finally { $key.Dispose() }
  return "$content.$(& $encode $signature)"
}
