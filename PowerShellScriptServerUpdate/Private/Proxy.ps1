function New-UpdateProxy {
  # Builds the proxy object. It authenticates with the Windows credentials of the current account.
  param([Parameter(Mandatory)][string]$ProxyUri)
  $value = if ($ProxyUri -match '^[a-z][a-z0-9+.-]*://') { $ProxyUri } else { "http://$ProxyUri" }
  $proxy = [System.Net.WebProxy]::new($value.TrimEnd('/'))
  $proxy.BypassProxyOnLocal = $true
  $proxy.Credentials = [System.Net.CredentialCache]::DefaultNetworkCredentials
  return $proxy
}

function Enable-SessionProxy {
  # Applies the proxy to this process and returns the previous state for Restore-SessionProxy.
  param([Parameter(Mandatory)][System.Net.WebProxy]$Proxy)
  $state = @{
    HttpClient = [System.Net.Http.HttpClient]::DefaultProxy
    WebRequest = [System.Net.WebRequest]::DefaultWebProxy
    HTTP_PROXY = $env:HTTP_PROXY
    HTTPS_PROXY = $env:HTTPS_PROXY
    NO_PROXY = $env:NO_PROXY
  }
  $address = $Proxy.Address.AbsoluteUri.TrimEnd('/')
  # HttpClient: Find-Module/Save-Module (PSGallery)
  [System.Net.Http.HttpClient]::DefaultProxy = $Proxy
  # WebRequest: legacy .NET requests
  [System.Net.WebRequest]::DefaultWebProxy = $Proxy
  # Environment variables for child processes (VS Code CLI extension update, git, ...)
  $env:HTTP_PROXY = $address
  $env:HTTPS_PROXY = $address
  $env:NO_PROXY = 'localhost,127.0.0.1'
  return $state
}

function Restore-SessionProxy {
  param([Parameter(Mandatory)][hashtable]$State)
  [System.Net.Http.HttpClient]::DefaultProxy = $State.HttpClient
  [System.Net.WebRequest]::DefaultWebProxy = $State.WebRequest
  foreach ($name in 'HTTP_PROXY', 'HTTPS_PROXY', 'NO_PROXY') {
    # PowerShell would turn $null into an empty string, which sets the variable instead of removing it.
    $value = if ($null -eq $State[$name]) { [NullString]::Value } else { $State[$name] }
    [Environment]::SetEnvironmentVariable($name, $value)
  }
}
