import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/api/api_failure.dart';
import '../domain/canonical_route.dart';
import '../domain/ride.dart';
import '../domain/ride_member.dart';
import '../domain/route_candidate.dart';

typedef RideState = ({
  Ride ride,
  CanonicalRoute? activeRoute,
  List<RideMember> members,
  String myMemberId,
});

typedef CreatedRide = ({Ride ride, RideMember member});

typedef PlaceSuggestion = ({String placeId, String description});

typedef PlaceDetails = ({String placeId, String name, double lat, double lng});

abstract interface class RideApiClient {
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body);
}

class SupabaseRideApiClient implements RideApiClient {
  SupabaseRideApiClient(this._client);
  final SupabaseClient _client;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    final response = await _client.functions.invoke('ride-api', body: body);
    return Map<String, dynamic>.from(response.data as Map);
  }
}

class RideApi {
  RideApi(this._client);
  final RideApiClient _client;

  Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
    final data = await _client.invoke(body);
    if (data['error'] != null) {
      throw ApiFailure.fromBackendCode(data['error'] as String);
    }
    return data;
  }

  RideState _stateFromJson(Map<String, dynamic> data) => (
        ride: Ride.fromJson(data['ride'] as Map<String, dynamic>),
        activeRoute: data['activeRoute'] == null
            ? null
            : CanonicalRoute.fromJson(data['activeRoute'] as Map<String, dynamic>),
        members: (data['members'] as List)
            .map((e) => RideMember.fromJson(e as Map<String, dynamic>))
            .toList(),
        myMemberId: data['myMemberId'] as String,
      );

  Future<CreatedRide> createRide({
    required String displayName,
    String? name,
    required String originPlaceId,
    required String originName,
    required double originLat,
    required double originLng,
    required String destinationPlaceId,
    required String destinationName,
    required double destinationLat,
    required double destinationLng,
    String travelMode = 'DRIVE',
    int behindThresholdM = 800,
  }) async {
    final data = await _invoke({
      'action': 'create',
      'displayName': displayName,
      'name': name,
      'originPlaceId': originPlaceId,
      'originName': originName,
      'originLat': originLat,
      'originLng': originLng,
      'destinationPlaceId': destinationPlaceId,
      'destinationName': destinationName,
      'destinationLat': destinationLat,
      'destinationLng': destinationLng,
      'travelMode': travelMode,
      'behindThresholdM': behindThresholdM,
    });
    return (
      ride: Ride.fromJson(data['ride'] as Map<String, dynamic>),
      member: RideMember.fromJson(data['member'] as Map<String, dynamic>),
    );
  }

  Future<Ride> previewRide(String code) async {
    final data = await _invoke({'action': 'preview', 'code': code});
    return Ride.fromJson(data['ride'] as Map<String, dynamic>);
  }

  Future<RideState> joinRide(String code, String displayName) async {
    final data = await _invoke({'action': 'join', 'code': code, 'displayName': displayName});
    return _stateFromJson(data);
  }

  Future<RideState> getState(String rideId) async {
    final data = await _invoke({'action': 'state', 'rideId': rideId});
    return _stateFromJson(data);
  }

  Future<List<PlaceSuggestion>> searchPlaces(String input, String sessionToken) async {
    final data = await _invoke({
      'action': 'place_search',
      'input': input,
      'sessionToken': sessionToken,
    });
    return (data['suggestions'] as List)
        .map(
          (e) => (
            placeId: (e as Map<String, dynamic>)['placeId'] as String,
            description: e['description'] as String,
          ),
        )
        .toList();
  }

  Future<PlaceDetails> getPlaceDetails(String placeId, String sessionToken) async {
    final data = await _invoke({
      'action': 'place_details',
      'placeId': placeId,
      'sessionToken': sessionToken,
    });
    final place = data['place'] as Map<String, dynamic>;
    return (
      placeId: place['placeId'] as String,
      name: place['name'] as String,
      lat: (place['lat'] as num).toDouble(),
      lng: (place['lng'] as num).toDouble(),
    );
  }

  Future<List<RouteCandidate>> getRouteOptions(String rideId) async {
    final data = await _invoke({'action': 'route_options', 'rideId': rideId});
    return (data['candidates'] as List)
        .map((e) => RouteCandidate.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<CanonicalRoute> selectRoute(String rideId, RouteCandidate candidate) async {
    final data = await _invoke({
      'action': 'select_route',
      'rideId': rideId,
      'candidate': candidate.toJson(),
    });
    return CanonicalRoute.fromJson(data['activeRoute'] as Map<String, dynamic>);
  }

  Future<Ride> startRide(String rideId) async {
    final data = await _invoke({'action': 'start', 'rideId': rideId});
    return Ride.fromJson(data['ride'] as Map<String, dynamic>);
  }
}
