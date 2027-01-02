function Assert-UpdateEnvironment {
  # Throws when this session cannot run the updates: Windows only, elevated, and not inside VS Code.
  if (-not $IsWindows) {
    throw 'PowerShellScriptServerUpdate only supports Windows.'
  }
  if ($Host.Name -match 'Visual Studio Code') {
    throw 'This command closes VS Code while updating it. Run it in an elevated PowerShell 7 window instead of the VS Code terminal.'
  }
  $identity = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
  if (-not $identity.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Administrator rights are required. Start PowerShell 7 with "Run as administrator" and try again.'
  }
}
