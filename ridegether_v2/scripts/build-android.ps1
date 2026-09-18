param(
    [ValidateSet('debug', 'release')][string]$Mode = 'release',
    [string]$ConfigPath = ''
)
$ErrorActionPreference = 'Stop'
$appRoot = Split-Path -Parent $PSScriptRoot
if (!$ConfigPath) { $ConfigPath = Join-Path $appRoot 'config/android.local.json' }
if (!(Test-Path -LiteralPath $ConfigPath)) { throw 'Copy config/android.example.json to config/android.local.json and fill in the public Supabase settings.' }
$config = Get-Content -Raw -LiteralPath $ConfigPath | ConvertFrom-Json
if (!$config.SUPABASE_URL -or !$config.SUPABASE_PUBLISHABLE_KEY -or !$config.RIDE_API_FUNCTION) {
    throw 'The build configuration needs SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, and RIDE_API_FUNCTION.'
}
$keyPath = Join-Path $appRoot 'android/app/secrets.properties'
if (!(Test-Path -LiteralPath $keyPath)) { throw 'Create android/app/secrets.properties with MAPS_API_KEY=your Android-restricted key.' }
$keyText = Get-Content -Raw -LiteralPath $keyPath
if ($keyText -notmatch '(?m)^\s*MAPS_API_KEY\s*=\s*AIza[A-Za-z0-9_-]{30,}\s*$') {
    throw 'secrets.properties does not contain a real Android Maps/Navigation API key.'
}
# The wrapper JVM also needs proxy flags on corporate networks.
$previousJavaOptions = $env:_JAVA_OPTIONS
if ($env:HTTP_PROXY) {
    $proxyAddress = [Uri]$env:HTTP_PROXY
    if (!$proxyAddress.IsAbsoluteUri) { $proxyAddress = [Uri]('http://' + $env:HTTP_PROXY) }
    $env:_JAVA_OPTIONS = "$previousJavaOptions -Djava.net.preferIPv4Stack=true -Dhttp.proxyHost=$($proxyAddress.Host) -Dhttp.proxyPort=$($proxyAddress.Port) -Dhttps.proxyHost=$($proxyAddress.Host) -Dhttps.proxyPort=$($proxyAddress.Port)"
}
Push-Location $appRoot
try {
    $arguments = @('build', 'apk', "--$Mode", "--dart-define-from-file=$ConfigPath")
    if ($Mode -eq 'release') { $arguments += '--split-per-abi' }
    & flutter @arguments
    if ($LASTEXITCODE -ne 0) { throw "Flutter build failed ($LASTEXITCODE)." }
    Write-Output 'APKs (locally signed for device testing):'
    Get-ChildItem -LiteralPath (Join-Path $appRoot 'build/app/outputs/flutter-apk') -Filter "*$Mode.apk" |
        Select-Object FullName, Length, LastWriteTime
} finally {
    Pop-Location
    $env:_JAVA_OPTIONS = $previousJavaOptions
}
