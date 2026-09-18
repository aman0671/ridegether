param([switch]$CheckGoogle)
$ErrorActionPreference = 'Stop'
$appRoot = Split-Path -Parent $PSScriptRoot
$config = Get-Content -Raw -LiteralPath (Join-Path $appRoot 'config/android.local.json') | ConvertFrom-Json
$headers = @{apikey=$config.SUPABASE_PUBLISHABLE_KEY}
function New-TestSession {
    $session = Invoke-RestMethod -Method Post -Uri ($config.SUPABASE_URL + '/auth/v1/signup') -Headers $headers -ContentType 'application/json' -Body '{"data":{"purpose":"android_integration_verification"}}'
    return $session.access_token
}
function Invoke-RideAction([string]$Token, [hashtable]$Body) {
    $requestHeaders = @{apikey=$config.SUPABASE_PUBLISHABLE_KEY; Authorization=('Bearer ' + $Token)}
    try {
        return Invoke-RestMethod -Method Post -Uri ($config.SUPABASE_URL + '/functions/v1/' + $config.RIDE_API_FUNCTION) -Headers $requestHeaders -ContentType 'application/json' -Body ($Body | ConvertTo-Json -Depth 8 -Compress)
    } catch {
        if ($_.ErrorDetails.Message) {
            try { return ($_.ErrorDetails.Message | ConvertFrom-Json) } catch {}
        }
        $response = $_.Exception.Response
        if ($response) {
            $reader = New-Object System.IO.StreamReader($response.GetResponseStream())
            $responseBody = $reader.ReadToEnd()
            $reader.Dispose()
            if ($responseBody) { return ($responseBody | ConvertFrom-Json) }
        }
        throw 'HTTP request failed without a JSON response.'
    }
}
function Assert-Result([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
    Write-Output ('PASS: ' + $Message)
}
$leaderToken = New-TestSession
$riderToken = New-TestSession
Write-Output 'Anonymous test sessions created (tokens kept in memory).'
$rideId = $null
try {
    $origin = @{
        placeId=''; name='New Delhi test origin'; lat=28.6139; lng=77.2090
    }
    $destination = @{
        placeId=''; name='Gurugram test destination'; lat=28.4595; lng=77.0266
    }
    if ($CheckGoogle) {
        $originSessionToken = [guid]::NewGuid().ToString()
        $originSearch = Invoke-RideAction $leaderToken @{action='place_search'; input='India Gate New Delhi'; sessionToken=$originSessionToken}
        Assert-Result ($originSearch.suggestions.Count -gt 0) 'Google Places returns origin suggestions'
        $originDetails = Invoke-RideAction $leaderToken @{action='place_details'; placeId=$originSearch.suggestions[0].placeId; sessionToken=$originSessionToken}
        Assert-Result ($originDetails.place.placeId -and $originDetails.place.lat -and $originDetails.place.lng) 'Google Places returns origin details'
        $origin = @{
            placeId=$originDetails.place.placeId; name=$originDetails.place.name;
            lat=$originDetails.place.lat; lng=$originDetails.place.lng
        }

        $destinationSessionToken = [guid]::NewGuid().ToString()
        $destinationSearch = Invoke-RideAction $leaderToken @{action='place_search'; input='Cyber Hub Gurugram'; sessionToken=$destinationSessionToken}
        Assert-Result ($destinationSearch.suggestions.Count -gt 0) 'Google Places returns destination suggestions'
        $destinationDetails = Invoke-RideAction $leaderToken @{action='place_details'; placeId=$destinationSearch.suggestions[0].placeId; sessionToken=$destinationSessionToken}
        Assert-Result ($destinationDetails.place.placeId -and $destinationDetails.place.lat -and $destinationDetails.place.lng) 'Google Places returns destination details'
        $destination = @{
            placeId=$destinationDetails.place.placeId; name=$destinationDetails.place.name;
            lat=$destinationDetails.place.lat; lng=$destinationDetails.place.lng
        }
    }

    $created = Invoke-RideAction $leaderToken @{
        action='create'; displayName='Android test leader'; name='Android integration verification';
        originPlaceId=$origin.placeId; originName=$origin.name; originLat=$origin.lat; originLng=$origin.lng;
        destinationPlaceId=$destination.placeId; destinationName=$destination.name; destinationLat=$destination.lat; destinationLng=$destination.lng;
        travelMode='DRIVE'; behindThresholdM=800
    }
    if (!$created.ride.id) { throw ('Create failed: ' + ($created | ConvertTo-Json -Compress)) }
    $rideId = $created.ride.id
    Assert-Result ($created.member.role -eq 'leader') 'Authenticated leader can create a live ride'
    $joined = Invoke-RideAction $riderToken @{action='join'; code=$created.ride.code.ToLower(); displayName='Android test rider'}
    Assert-Result ($joined.members.Count -eq 2 -and $joined.myMemberId) 'A second authenticated user can join using a lowercase code'
    $state = Invoke-RideAction $leaderToken @{action='state'; rideId=$rideId}
    Assert-Result ($state.members.Count -eq 2) 'Live state contains both riders'
    $denied = Invoke-RideAction $riderToken @{action='end'; rideId=$rideId}
    Assert-Result ($denied.error -eq 'leader_only') 'A rider cannot end the leader ride'
    $start = Invoke-RideAction $leaderToken @{action='start'; rideId=$rideId}
    Assert-Result ($start.error -eq 'route_required') 'Starting without a selected route is rejected'
    $left = Invoke-RideAction $riderToken @{action='leave'; rideId=$rideId}
    Assert-Result ($left.left -eq $true) 'A rider can leave'
    $revoked = Invoke-RideAction $riderToken @{action='state'; rideId=$rideId}
    Assert-Result ($revoked.error -eq 'not_a_member') 'Leaving immediately revokes ride-state access'
    $rejoined = Invoke-RideAction $riderToken @{action='join'; code=$created.ride.code; displayName='Android test rider'}
    Assert-Result ($rejoined.members.Count -eq 2) 'Rejoining restores membership without duplicate riders'
    if ($CheckGoogle) {
        $routeOptions = Invoke-RideAction $leaderToken @{action='route_options'; rideId=$rideId}
        Assert-Result ($routeOptions.candidates.Count -gt 0) 'Google Routes returns route candidates'
        $selected = Invoke-RideAction $leaderToken @{action='select_route'; rideId=$rideId; candidate=$routeOptions.candidates[0]}
        Assert-Result ($selected.activeRoute.version -eq 1 -and $selected.activeRoute.routeToken) 'Leader can select the canonical Google route'
        $started = Invoke-RideAction $leaderToken @{action='start'; rideId=$rideId}
        Assert-Result ($started.ride.status -eq 'active') 'Leader can start a ride with the selected route'
        $activeState = Invoke-RideAction $riderToken @{action='state'; rideId=$rideId}
        Assert-Result ($activeState.ride.status -eq 'active' -and $activeState.activeRoute.version -eq 1) 'Late-joined rider receives the active canonical route'
    } else {
        $places = Invoke-RideAction $leaderToken @{action='place_search'; input='India Gate New Delhi'; sessionToken=[guid]::NewGuid().ToString()}
        if ($places.error) {
            Write-Output ('Google Places status: ' + $places.error)
        } else {
            Assert-Result ($places.suggestions.Count -gt 0) 'Google Places returns live suggestions'
        }
    }
} finally {
    if ($rideId) {
        $ended = Invoke-RideAction $leaderToken @{action='end'; rideId=$rideId}
        Assert-Result ($ended.ride.status -eq 'ended') 'Test ride ended and live access cleaned up'
        $afterEnd = Invoke-RideAction $riderToken @{action='state'; rideId=$rideId}
        Assert-Result ($afterEnd.error -eq 'ride_not_found') 'Ended ride rejects further state reads'
    }
}
