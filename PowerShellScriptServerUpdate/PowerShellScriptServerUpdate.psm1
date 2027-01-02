foreach ($folder in 'Private', 'Public') {
  foreach ($file in Get-ChildItem -Path (Join-Path -Path $PSScriptRoot -ChildPath $folder) -Filter '*.ps1') {
    . $file.FullName
  }
}
Export-ModuleMember -Function 'Update-ScriptServer', 'Test-PowerShellUpdate'
