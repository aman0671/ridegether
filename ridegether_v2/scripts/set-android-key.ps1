$ErrorActionPreference = 'Stop'
$appRoot = Split-Path -Parent $PSScriptRoot
$keyPath = Join-Path $appRoot 'android/app/secrets.properties'
$secureKey = Read-Host 'Paste the Android-restricted Google API key (input is hidden)' -AsSecureString
$keyPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureKey)
try {
    $plainKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($keyPointer)
    if ($plainKey -notmatch '^AIza[A-Za-z0-9_-]{30,}$') {
        throw 'That does not look like a Google API key. No file was written.'
    }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($keyPath, "MAPS_API_KEY=$plainKey`r`n", $utf8)
    Write-Output 'Saved the Android key to android/app/secrets.properties (git-ignored).'
} finally {
    if ($keyPointer -ne [IntPtr]::Zero) {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($keyPointer)
    }
    $plainKey = $null
}
