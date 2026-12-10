param(
    [switch]$CheckGoogle,
    [switch]$AttackCases,
    [switch]$PersistentConnections,
    [switch]$ValidateOnly,
    [string]$ConfigPath
)
$ErrorActionPreference = 'Stop'
if ($PersistentConnections -and !$AttackCases) { throw 'Persistent connection tests require AttackCases.' }
if ($PersistentConnections -and $CheckGoogle) { throw 'The isolated socket fixture is not a Google navigation test.' }
$appRoot = Split-Path -Parent $PSScriptRoot
if (!$ConfigPath) { $ConfigPath = Join-Path $appRoot 'config/android.local.json' }
$config = Get-Content -Raw -LiteralPath $ConfigPath | ConvertFrom-Json
$apiUri = [uri]$config.SUPABASE_URL
if ($apiUri.Scheme -ne 'http' -or $apiUri.Host -notin @('127.0.0.1', 'localhost') -or
    $apiUri.Port -ne 54321 -or $apiUri.UserInfo -or $apiUri.Query -or $apiUri.Fragment -or
    $apiUri.AbsolutePath -ne '/' -or $config.RIDE_API_FUNCTION -ne 'ride-api-v2' -or
    (Test-Path (Join-Path $appRoot 'supabase/.temp/project-ref'))) {
    throw 'Refusing live backend tests outside the isolated loopback Supabase stack.'
}
if ($ValidateOnly) {
    Write-Output 'PASS: isolated loopback test configuration'
    return
}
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
function Get-TestUserId([string]$Token) {
    $payload = $Token.Split('.')[1].Replace('-', '+').Replace('_', '/')
    $payload += '=' * ((4 - $payload.Length % 4) % 4)
    return ([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($payload)) | ConvertFrom-Json).sub
}
function Invoke-ClientProbe([string]$Token, [string]$Path, [string]$Method = 'GET', $Body = $null, [string]$ContentType = 'application/json') {
    $arguments = @{
        Uri=($config.SUPABASE_URL + $Path); Method=$Method; UseBasicParsing=$true;
        Headers=@{apikey=$config.SUPABASE_PUBLISHABLE_KEY; Authorization=('Bearer ' + $Token)};
        ContentType=$ContentType
    }
    if ($null -ne $Body) { $arguments.Body = $Body }
    try {
        $response = Invoke-WebRequest @arguments
        return @{Status=[int]$response.StatusCode}
    } catch {
        if (!$_.Exception.Response) { throw }
        $data = $null
        if ($_.ErrorDetails.Message) {
            try { $data = $_.ErrorDetails.Message | ConvertFrom-Json } catch {}
        }
        if (!$data) {
            $reader = [System.IO.StreamReader]::new($_.Exception.Response.GetResponseStream())
            try {
                $body = $reader.ReadToEnd()
                if ($body) { $data = $body | ConvertFrom-Json }
            } finally { $reader.Dispose() }
        }
        return @{Status=[int]$_.Exception.Response.StatusCode; Data=$data}
    }
}
function Test-PrivateRideJoin([string]$Token, [string]$RideId, [switch]$RetainConnection, [string]$MemberId) {
    if (!$MemberId) { throw 'A member-specific inbox is required.' }
    $uri = [System.UriBuilder]::new($config.SUPABASE_URL)
    $uri.Scheme = 'ws'
    $uri.Path = '/realtime/v1/websocket'
    $uri.Query = 'apikey=' + [uri]::EscapeDataString($config.SUPABASE_PUBLISHABLE_KEY) + '&vsn=1.0.0'
    $socket = [System.Net.WebSockets.ClientWebSocket]::new()
    $socket.Options.Proxy = $null
    $socket.Options.SetRequestHeader('Authorization', 'Bearer ' + $Token)
    $timeout = [System.Threading.CancellationTokenSource]::new(8000)
    $retained = $false
    try {
        $null = $socket.ConnectAsync($uri.Uri, $timeout.Token).GetAwaiter().GetResult()
        $message = @{
            topic=('realtime:ride:' + $RideId + ':member:' + $MemberId + ':live'); event='phx_join'; ref='1';
            payload=@{access_token=$Token; config=@{private=$true; broadcast=@{self=[bool]$RetainConnection}; presence=@{enabled=$false}}}
        } | ConvertTo-Json -Depth 8 -Compress
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($message)
        $null = $socket.SendAsync([ArraySegment[byte]]::new($bytes), [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $timeout.Token).GetAwaiter().GetResult()
        while (!$timeout.IsCancellationRequested) {
            $buffer = [byte[]]::new(8192)
            $stream = [System.IO.MemoryStream]::new()
            try {
                do {
                    $received = $socket.ReceiveAsync([ArraySegment[byte]]::new($buffer), $timeout.Token).GetAwaiter().GetResult()
                    if ($received.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { throw 'Realtime closed before authorization replied.' }
                    $stream.Write($buffer, 0, $received.Count)
                } while (!$received.EndOfMessage)
                $reply = [System.Text.Encoding]::UTF8.GetString($stream.ToArray()) | ConvertFrom-Json
                if ($reply.event -eq 'phx_reply' -and $reply.ref -eq '1') {
                    if ($RetainConnection -and $reply.payload.status -eq 'ok') {
                        $retained = $true
                        return $socket
                    }
                    return $reply.payload.status -eq 'ok'
                }
            } finally { $stream.Dispose() }
        }
        throw 'Realtime authorization timed out; not classified as an access denial.'
    } finally {
        if (!$retained) { $socket.Dispose() }
        $timeout.Dispose()
    }
}
function Send-PrivateRideProbe([string]$Token, [string]$RideId, [double]$Marker) {
    $result = Invoke-RideAction $Token @{
        action='location';rideId=$RideId;latitude=0;longitude=0;
        routeProgressM=$Marker;routeVersion=1;navigationState='onRoute';
        recordedAt=[DateTime]::UtcNow.ToString('o')
    }
    if ($result.error) { throw ('Authenticated probe publication failed: ' + $result.error) }
}
function Receive-PrivateRideProbe($Socket, [double]$Marker) {
    $timeout = [System.Threading.CancellationTokenSource]::new(4000)
    try {
        while (!$timeout.IsCancellationRequested) {
            $buffer = [byte[]]::new(8192)
            $stream = [System.IO.MemoryStream]::new()
            try {
                do {
                    $received = $Socket.ReceiveAsync([ArraySegment[byte]]::new($buffer), $timeout.Token).GetAwaiter().GetResult()
                    if ($received.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { return $false }
                    $stream.Write($buffer, 0, $received.Count)
                } while (!$received.EndOfMessage)
                $reply = [System.Text.Encoding]::UTF8.GetString($stream.ToArray()) | ConvertFrom-Json
                if ($reply.event -eq 'broadcast' -and $reply.payload.event -eq 'position' -and $reply.payload.payload.routeProgressM -eq $Marker) { return $true }
            } finally { $stream.Dispose() }
        }
        return $false
    } catch [System.OperationCanceledException] {
        return $false
    } finally { $timeout.Dispose() }
}
$leaderToken = $null
$riderToken = $null
$outsiderToken = $null
$avatarPath = $null
$riderSocket = $null
$leaderSocket = $null
$rideId = $null
$createOperationId = [guid]::NewGuid().ToString()
try {
    $leaderToken = New-TestSession
    $riderToken = New-TestSession
    if ($AttackCases) { $outsiderToken = New-TestSession }
    Write-Output 'Anonymous test sessions created (tokens kept in memory).'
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
        operationId=$createOperationId;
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
    if ($AttackCases) {
        $replay = Invoke-RideAction $leaderToken @{action='operation_state'; operationId=$createOperationId; operationType='create'}
        Assert-Result ($replay.rideId -eq $rideId -and $replay.resultAvailable) 'The operation owner can recover Create'
        $foreignReplay = Invoke-RideAction $riderToken @{action='operation_state'; operationId=$createOperationId; operationType='create'}
        Assert-Result ($foreignReplay.error -eq 'operation_not_found' -and !$foreignReplay.rideId -and !$foreignReplay.resultAvailable) 'Another user cannot recover the leader operation UUID'
        $modeDenied = Invoke-RideAction $riderToken @{action='set_travel_mode'; rideId=$rideId; travelMode='TWO_WHEELER'}
        Assert-Result ($modeDenied.error -eq 'leader_only') 'A rider cannot change group travel mode'
        $startDenied = Invoke-RideAction $riderToken @{action='start'; rideId=$rideId; operationId=[guid]::NewGuid().ToString()}
        Assert-Result ($startDenied.error -eq 'leader_only') 'A rider cannot start the group ride'
        Assert-Result (Test-PrivateRideJoin $riderToken $rideId -MemberId $joined.myMemberId) 'An authorized rider can join its private Realtime inbox'
        Assert-Result (!(Test-PrivateRideJoin $outsiderToken $rideId -MemberId $joined.myMemberId)) 'An unrelated user cannot join the private Realtime inbox'
        $avatarPath = (Get-TestUserId $riderToken) + '/avatar.jpg'
        $image = [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jhGQAAAAASUVORK5CYII=')
        $upload = Invoke-ClientProbe $riderToken ('/storage/v1/object/ride-avatars/' + $avatarPath) 'POST' $image 'image/png'
        Assert-Result ($upload.Status -eq 200) 'The owner can upload the canonical test avatar'
        $attached = Invoke-RideAction $riderToken @{action='set_avatar';rideId=$rideId;avatarPath=$avatarPath}
        Assert-Result (!$attached.error) 'The owned avatar attaches to the current ride'
        $shared = Invoke-ClientProbe $leaderToken ('/storage/v1/object/authenticated/ride-avatars/' + $avatarPath)
        Assert-Result ($shared.Status -eq 200) 'A same-ride member can read the canonical avatar'
        $foreign = Invoke-ClientProbe $outsiderToken ('/storage/v1/object/authenticated/ride-avatars/' + $avatarPath)
        Assert-Result ($foreign.Status -in @(401,403,404) -or $foreign.Data.statusCode -in @('403','404')) ('An unrelated user cannot read the private avatar (HTTP ' + $foreign.Status + ', Storage ' + $foreign.Data.statusCode + ')')
        $foreignWrite = Invoke-ClientProbe $outsiderToken ('/storage/v1/object/ride-avatars/' + $avatarPath) 'POST' $image 'image/png'
        Assert-Result ($foreignWrite.Status -in @(401,403) -or $foreignWrite.Data.statusCode -eq '403') 'An unrelated user cannot overwrite the private avatar'
    }
    $denied = Invoke-RideAction $riderToken @{action='end'; rideId=$rideId}
    Assert-Result ($denied.error -eq 'leader_only') 'A rider cannot end the leader ride'
    $start = Invoke-RideAction $leaderToken @{action='start'; rideId=$rideId}
    Assert-Result ($start.error -eq 'route_required') 'Starting without a selected route is rejected'
    if ($PersistentConnections) {
        $fixtureRide = ([guid]$rideId).ToString()
        $fixtureLeader = ([guid](Get-TestUserId $leaderToken)).ToString()
        $fixtureSql = "select public.ride_api_v2_select_route('$fixtureRide'::uuid,'$fixtureLeader'::uuid,'audit-fixture','??_ibE_ibE',1000,600)"
        $null = & "$env:LOCALAPPDATA\Programs\DockerDesktop\resources\bin\docker.exe" exec supabase_db_ridegether_v2 psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q -At -c $fixtureSql
        Assert-Result ($LASTEXITCODE -eq 0) 'The isolated database socket fixture has a route version'
        $started = Invoke-RideAction $leaderToken @{action='start';rideId=$rideId;operationId=[guid]::NewGuid().ToString()}
        Assert-Result ($started.ride.status -eq 'active') 'The isolated socket fixture is active'
        $riderSocket = Test-PrivateRideJoin $riderToken $rideId -RetainConnection -MemberId $joined.myMemberId
        $leaderSocket = Test-PrivateRideJoin $leaderToken $rideId -RetainConnection -MemberId $created.member.id
        $beforeLeave = 1.0
        Send-PrivateRideProbe $leaderToken $rideId $beforeLeave
        Assert-Result (Receive-PrivateRideProbe $leaderSocket $beforeLeave) 'The authorized publisher receives its probe control'
        Assert-Result (Receive-PrivateRideProbe $riderSocket $beforeLeave) 'The connected rider receives the pre-leave probe'
    }
    $left = Invoke-RideAction $riderToken @{action='leave'; rideId=$rideId}
    Assert-Result ($left.left -eq $true) 'A rider can leave'
    $revoked = Invoke-RideAction $riderToken @{action='state'; rideId=$rideId}
    Assert-Result ($revoked.error -eq 'not_a_member') 'Leaving immediately revokes ride-state access'
    if ($PersistentConnections) {
        $afterLeave = 2.0
        Send-PrivateRideProbe $leaderToken $rideId $afterLeave
        Assert-Result (Receive-PrivateRideProbe $leaderSocket $afterLeave) 'The authorized publisher receives its post-leave control'
        Assert-Result (!(Receive-PrivateRideProbe $riderSocket $afterLeave)) 'An already-open departed socket cannot receive new ride payloads'
    }
    if ($AttackCases) {
        Assert-Result (!(Test-PrivateRideJoin $riderToken $rideId -MemberId $joined.myMemberId)) 'A departed rider cannot rejoin the private Realtime inbox'
    }
    $rejoined = Invoke-RideAction $riderToken @{action='join'; code=$created.ride.code; displayName='Android test rider'}
    Assert-Result ($rejoined.members.Count -eq 2) 'Rejoining restores membership without duplicate riders'
    if ($AttackCases) {
        Assert-Result (Test-PrivateRideJoin $riderToken $rideId -MemberId $rejoined.myMemberId) 'Rejoining restores private Realtime authorization'
    }
    if ($CheckGoogle) {
        $routeOptions = Invoke-RideAction $leaderToken @{action='route_options'; rideId=$rideId}
        Assert-Result ($routeOptions.candidates.Count -gt 0) 'Google Routes returns route candidates'
        $selected = Invoke-RideAction $leaderToken @{action='select_route'; rideId=$rideId; candidate=$routeOptions.candidates[0]}
        Assert-Result ($selected.activeRoute.version -eq 1 -and $selected.activeRoute.routeToken) 'Leader can select the canonical Google route'
        $started = Invoke-RideAction $leaderToken @{action='start'; rideId=$rideId}
        Assert-Result ($started.ride.status -eq 'active') 'Leader can start a ride with the selected route'
        $activeState = Invoke-RideAction $riderToken @{action='state'; rideId=$rideId}
        Assert-Result ($activeState.ride.status -eq 'active' -and $activeState.activeRoute.version -eq 1) 'Late-joined rider receives the active canonical route'
    } elseif (!$AttackCases) {
        $places = Invoke-RideAction $leaderToken @{action='place_search'; input='India Gate New Delhi'; sessionToken=[guid]::NewGuid().ToString()}
        if ($places.error) {
            Write-Output ('Google Places status: ' + $places.error)
        } else {
            Assert-Result ($places.suggestions.Count -gt 0) 'Google Places returns live suggestions'
        }
    }
    if ($AttackCases) {
        $attackHeaders = @{apikey=$config.SUPABASE_PUBLISHABLE_KEY; Authorization=('Bearer ' + $riderToken)}
        foreach ($table in @('rides', 'ride_members', 'ride_routes', 'last_locations', 'ride_events', 'ride_event_acknowledgements', 'ride_route_progress', 'ride_waypoint_arrivals', 'ride_route_progress_operations', 'user_entitlements')) {
            $uri = $config.SUPABASE_URL + '/rest/v1/' + $table + '?select=*'
            try {
                $rows = Invoke-RestMethod -Method Get -Uri $uri -Headers $attackHeaders
                Assert-Result (@($rows).Count -eq 0) ('Direct client cannot read protected table ' + $table)
            } catch {
                if (!$_.Exception.Response -or [int]$_.Exception.Response.StatusCode -notin @(401, 403)) { throw }
                Write-Output ('PASS: direct client denied protected table ' + $table)
            }
        }
    }
} finally {
    if ($riderSocket) { $riderSocket.Dispose() }
    if ($leaderSocket) { $leaderSocket.Dispose() }
    if ($avatarPath -and $riderToken) {
        $null = Invoke-ClientProbe $riderToken '/storage/v1/object/ride-avatars' 'DELETE' (@{prefixes=@($avatarPath)} | ConvertTo-Json -Compress)
    }
    if ($rideId) {
        $ended = Invoke-RideAction $leaderToken @{action='end'; rideId=$rideId}
        Assert-Result ($ended.ride.status -eq 'ended') 'Test ride ended and live access cleaned up'
        $afterEnd = Invoke-RideAction $riderToken @{action='state'; rideId=$rideId}
        Assert-Result ($afterEnd.error -in @('ride_not_found', 'not_a_member', 'unauthorized')) 'Ended ride rejects further state reads'
    }
    foreach ($token in @($leaderToken, $riderToken, $outsiderToken) | Where-Object { $_ }) {
        $cleanup = Invoke-RideAction $token @{action='delete_account'; endLedRides=$false}
        Assert-Result ($cleanup.error -in @($null, 'unauthorized')) 'Disposable test identity cleanup completed or token was already revoked'
    }
    Remove-Variable leaderToken,riderToken,outsiderToken,token,headers,attackHeaders -ErrorAction SilentlyContinue
}
