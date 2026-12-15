[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'
$appRoot = Split-Path -Parent $PSScriptRoot
$repoRoot = Split-Path -Parent $appRoot
$failures = [System.Collections.Generic.List[string]]::new()
$supabaseStartedHere = $false

$flutter = "$env:LOCALAPPDATA\RideGetherDevTools\flutter-3.47.9\flutter\bin\flutter.bat"
$deno = "$env:LOCALAPPDATA\RideGetherDevTools\deno\deno.exe"
$node = "$env:LOCALAPPDATA\RideGetherDevTools\node-v26.14.0-win-x64\node.exe"
$supabase = "$env:LOCALAPPDATA\RideGetherDevTools\supabase\supabase.exe"
$dockerBin = "$env:LOCALAPPDATA\Programs\DockerDesktop\resources\bin"
$gradle = Join-Path $appRoot 'android\gradlew.bat'
$androidSdk = "$env:LOCALAPPDATA\RideGetherDevTools\android-sdk"
$javaHome = "$env:LOCALAPPDATA\RideGetherDevTools\jdk-17.0.21.1+2"

foreach ($requiredPath in @($flutter, $deno, $node, $supabase, $gradle)) {
    if (!(Test-Path -LiteralPath $requiredPath)) {
        throw "Required local test tool is missing: $requiredPath"
    }
}

$env:PATH = "$dockerBin;$androidSdk\platform-tools;" + $env:PATH
$env:ANDROID_HOME = $androidSdk
$env:ANDROID_SDK_ROOT = $androidSdk
$env:JAVA_HOME = $javaHome

function Invoke-Gate {
    param(
        [string]$Name,
        [string]$Executable,
        [string[]]$Arguments
    )

    Write-Host "`n=== $Name ===" -ForegroundColor Cyan
    try {
        & $Executable @Arguments
        $exitCode = $LASTEXITCODE
        if ($exitCode -ne 0) {
            [void]$script:failures.Add("$Name (exit $exitCode)")
        }
    } catch {
        [void]$script:failures.Add("$Name ($($_.Exception.GetType().Name))")
    }
}

function Test-LocalPort {
    param([int]$Port)

    $client = [System.Net.Sockets.TcpClient]::new()
    try {
        $pending = $client.BeginConnect('127.0.0.1', $Port, $null, $null)
        if (!$pending.AsyncWaitHandle.WaitOne(400)) { return $false }
        $client.EndConnect($pending)
        return $true
    } catch {
        return $false
    } finally {
        $client.Dispose()
    }
}

Push-Location $appRoot
try {
    $projectRef = Join-Path $appRoot 'supabase\.temp\project-ref'
    if (Test-Path -LiteralPath $projectRef) {
        throw 'Refusing database tests because this worktree is linked to a hosted Supabase project.'
    }
    if ($env:SUPABASE_DB_URL -and $env:SUPABASE_DB_URL -notmatch '^postgres(ql)?://[^/]*@(127\.0\.0\.1|localhost)(:\d+)?/') {
        throw 'Refusing database tests because SUPABASE_DB_URL is not loopback.'
    }

    if (!(Test-LocalPort 54322)) {
        Write-Host 'Starting isolated local Supabase services.' -ForegroundColor Yellow
        & $supabase start --exclude=studio,logflare,vector,supavisor *> $null
        if ($LASTEXITCODE -ne 0) {
            throw 'Local Supabase failed to start. No remote target was attempted.'
        }
        $supabaseStartedHere = $true
    }

    $statusLines = @(& $supabase status -o env 2>$null)
    if ($LASTEXITCODE -ne 0) { throw 'Local Supabase status is unavailable.' }
    $status = @{}
    foreach ($line in $statusLines) {
        if ([string]$line -match '^([A-Z0-9_]+)=(.*)$') {
            $status[$Matches[1]] = $Matches[2].Trim().Trim('"')
        }
    }
    $apiUrl = $status['API_URL']
    $publishableKey = $status['PUBLISHABLE_KEY']
    if (!$publishableKey) { $publishableKey = $status['ANON_KEY'] }
    if (!$publishableKey -or
        ($apiUrl -ne 'http://127.0.0.1:54321' -and
            $apiUrl -ne 'http://localhost:54321')) {
        throw 'Supabase did not report a loopback API URL and local publishable key.'
    }

    Invoke-Gate 'Flutter analysis' $flutter @('analyze')
    Invoke-Gate 'Flutter tests' $flutter @('test', '--concurrency=2', '--reporter', 'compact')

    $denoFiles = @(
        'supabase/functions/ride-api-v2/index.ts',
        'supabase/functions/ride-api-v2/handler.ts',
        'supabase/functions/ride-api-v2/ride_api_contract_test.ts',
        'supabase/functions/ride-api-v2/route_helpers.ts',
        'supabase/functions/ride-api-v2/route_helpers_test.ts',
        'supabase/migrations/20261202000000_ordered_route_waypoints.sql',
        'supabase/migrations/20261203000000_authoritative_route_progress.sql',
        'supabase/migrations/20261206000000_privileged_rpc_execution.sql',
        'supabase/migrations/20261206010000_recipient_realtime_delivery.sql',
        'supabase/migrations/20261206020000_waiting_route_revision.sql',
        'supabase/migrations/20261206030000_route_proposals.sql',
        'supabase/migrations/20261206040000_planned_stop_lifecycle.sql',
        'supabase/migrations/20261206050000_route_proposal_stop_plans.sql',
        'supabase/migrations/20261206060000_route_stop_etas.sql',
        'supabase/migrations/20261206060000_route_stop_etas.sql',
        'supabase/tests/route_waypoints.sql',
        'supabase/tests/privileged_rpc_boundary.sql',
        'supabase/tests/recipient_realtime_delivery.sql',
        'supabase/tests/waiting_route_revision.sql',
        'supabase/tests/route_proposals.sql',
        'supabase/tests/planned_stop_lifecycle.sql',
        'supabase/tests/live_rider_markers_rls.sql',
        'supabase/tests/route_progress.sql'
    )
    Invoke-Gate 'Deno format' $deno (@('fmt', '--check') + $denoFiles)
    Invoke-Gate 'Deno lint' $deno @(
        'lint',
        'supabase/functions/ride-api-v2/index.ts',
        'supabase/functions/ride-api-v2/route_helpers.ts',
        'supabase/functions/ride-api-v2/handler.ts',
        'supabase/functions/ride-api-v2/ride_api_contract_test.ts'
    )
    Invoke-Gate 'Edge API and route tests' $deno @(
        'test', '--allow-env', '--allow-read', '--quiet',
        'supabase/functions/ride-api-v2'
    )

    Invoke-Gate 'Local pgTAP database tests' $supabase @('test', 'db')

    Push-Location (Join-Path $appRoot 'android')
    try {
        Invoke-Gate 'Android unit tests and release lint' $gradle @(
            ':app:testDebugUnitTest', ':app:lintRelease', '--console=plain'
        )
    } finally {
        Pop-Location
    }

    $siteTests = @(
        Get-ChildItem (Join-Path $repoRoot 'ridegether_site\test') `
            -Filter '*.test.mjs' -ErrorAction SilentlyContinue |
            Sort-Object Name |
            ForEach-Object { $_.FullName }
    )
    if ($siteTests.Count -gt 0) {
        Invoke-Gate 'Website tests' $node (@('--test') + $siteTests)
    } else {
        Write-Host 'SKIP: No website Node tests found.' -ForegroundColor Yellow
    }

    Invoke-Gate 'Whitespace check' 'git.exe' @('-C', $repoRoot, 'diff', '--check')

    if ($failures.Count -gt 0) {
        Write-Host "`nFAILED GATES:" -ForegroundColor Red
        $failures | ForEach-Object { Write-Host "- $_" -ForegroundColor Red }
        exit 1
    }

    Write-Host "`nAll automated local gates passed." -ForegroundColor Green
    Write-Host 'Manual gates still require phone/DHU, Google Maps credentials, isolated integration, and explicit release approval.' -ForegroundColor Yellow
} finally {
    Pop-Location
    if ($supabaseStartedHere) {
        & $supabase stop *> $null
    }
}