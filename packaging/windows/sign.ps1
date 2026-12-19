# Owner-side: Authenticode signing and verification of FlexPlayer for Windows.
# Nothing here runs in CI. Needs the Windows SDK's signtool.exe and a code
# signing certificate in the current user's store (or a hardware token):
#   $env:FLEXPLAYER_CERT_THUMBPRINT  SHA-1 thumbprint of the signing certificate
#   $env:FLEXPLAYER_TIMESTAMP_URL     RFC 3161 timestamp server of your CA
# Order: sign FlexPlayer.exe and the bundled DLLs you ship, rebuild the
# installer and portable zip from the signed files, then sign the installer.
# Usage: pwsh packaging/windows/sign.ps1 -Release build\windows\x64\runner\Release -Installer dist\FlexPlayer-v1.7.1-windows-x64-setup.exe
param([Parameter(Mandatory)] [string]$Release, [string]$Installer)
$ErrorActionPreference = 'Stop'
if (-not $env:FLEXPLAYER_CERT_THUMBPRINT -or -not $env:FLEXPLAYER_TIMESTAMP_URL) { throw 'Set FLEXPLAYER_CERT_THUMBPRINT and FLEXPLAYER_TIMESTAMP_URL' }
$signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" | Sort-Object FullName | Select-Object -Last 1
function Sign([string]$file) {
  & $signtool.FullName sign /fd SHA256 /sha1 $env:FLEXPLAYER_CERT_THUMBPRINT /tr $env:FLEXPLAYER_TIMESTAMP_URL /td SHA256 $file
  if ($LASTEXITCODE) { throw "signing failed: $file" }
  & $signtool.FullName verify /pa /v $file
  if ($LASTEXITCODE) { throw "verification failed: $file" }
}
# Only files FlexPlayer itself builds or bundles; Microsoft's runtime DLLs are already signed by Microsoft.
Get-ChildItem $Release -Recurse -Include FlexPlayer.exe, *.dll | Where-Object {
  (Get-AuthenticodeSignature $_.FullName).Status -ne 'Valid'
} | ForEach-Object { Sign $_.FullName }
if ($Installer) { Sign $Installer }
Get-ChildItem $Release -Recurse -Include *.exe, *.dll | ForEach-Object {
  '{0,-40} {1}' -f $_.Name, (Get-AuthenticodeSignature $_.FullName).Status
}
