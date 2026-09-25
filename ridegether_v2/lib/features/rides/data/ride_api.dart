import 'dart:async';

import '../../auth/auth_bootstrap.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/api/api_failure.dart';
import '../../entitlement/domain/entitlement_state.dart';
import '../../group_riding/application/live_state_publisher.dart';
import '../../group_riding/domain/live_rider_state.dart';
import '../../integrity/application/integrity_request_signer.dart';
import '../../ride_events/domain/ride_event.dart';
import '../../ride_events/domain/sos_route_summary.dart';
import '../domain/canonical_route.dart';
import '../domain/ride.dart';
import '../domain/ride_member.dart';
import '../domain/ride_location_snapshot.dart';
import '../domain/route_candidate.dart';

typedef RideState = ({
  Ride ride,
  CanonicalRoute? activeRoute,
  List<RideMember> members,
  List<RideLocationSnapshot> locations,
  List<RideEvent> events,
  String myMemberId,
});

typedef CreatedRide = ({Ride ride, RideMember member});

typedef PlaceSuggestion = ({String placeId, String description});

typedef PlaceDetails = ({String placeId, String name, double lat, double lng});

enum AccountDeletionResult { complete, pending }

abstract interface class RideApiClient {
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body);
}

/// Authenticates before every API action, sharing an in-flight sign-in.
class AuthenticatedRideApiClient implements RideApiClient {
  AuthenticatedRideApiClient(this._inner, this._auth);
  final RideApiClient _inner;
  final AuthBootstrap _auth;
  Future<String>? _pendingAuthentication;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    final authentication = _pendingAuthentication ??= _auth
        .ensureAuthenticatedUserId();
    try {
      await authentication;
    } finally {
      if (identical(_pendingAuthentication, authentication)) {
        _pendingAuthentication = null;
      }
    }
    return _inner.invoke(body);
  }
}

class SupabaseRideApiClient implements RideApiClient {
  SupabaseRideApiClient(this._client, {this.functionName = 'ride-api-v2'});
  final String functionName;
  final SupabaseClient _client;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    final response = await _client.functions.invoke(functionName, body: body);
    return Map<String, dynamic>.from(response.data as Map);
  }
}

class RideApi implements LiveStateSnapshotPublisher {
  RideApi(this._client, {this.integritySigner, this.currentUserId});
  final RideApiClient _client;
  final IntegrityRequestSigner? integritySigner;
  final String? Function()? currentUserId;

  Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
    try {
      final data = await _client
          .invoke(body)
          .timeout(const Duration(seconds: 30));
      if (data['error'] != null) {
        throw ApiFailure.fromBackendCode(data['error'] as String);
      }
      return data;
    } on ApiFailure {
      rethrow;
    } on FunctionException catch (error) {
      final details = error.details;
      final code = details is Map ? details['error'] : null;
      throw ApiFailure.fromBackendCode(code is String ? code : 'server_error');
    } on AuthException {
      throw const ApiFailure(
        'Could not sign in. Check your connection and try again.',
      );
    } on TimeoutException {
      throw const ApiFailure('The request timed out. Please try again.');
    } on Exception {
      throw const ApiFailure(
        'Could not connect. Check your internet connection and try again.',
      );
    }
  }

  RideState _stateFromJson(Map<String, dynamic> data) => (
    ride: Ride.fromJson(data['ride'] as Map<String, dynamic>),
    activeRoute: data['activeRoute'] == null
        ? null
        : CanonicalRoute.fromJson(data['activeRoute'] as Map<String, dynamic>),
    members: (data['members'] as List)
        .map((e) => RideMember.fromJson(e as Map<String, dynamic>))
        .toList(),
    locations: (data['locations'] as List? ?? const [])
        .map((e) => RideLocationSnapshot.fromJson(e as Map<String, dynamic>))
        .toList(),
    events: (data['events'] as List? ?? const [])
        .map((e) => RideEvent.fromJson(e as Map<String, dynamic>))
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
    String travelMode = 'TWO_WHEELER',
    int behindThresholdM = 800,
  }) async {
    final body = <String, dynamic>{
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
    };
    final signer = integritySigner;
    final userId = currentUserId?.call();
    if (signer != null && userId != null) {
      final attestation = await signer.attest(
        operation: 'create',
        userId: userId,
        fields: {
          'displayName': displayName,
          'name': name ?? '',
          'originPlaceId': originPlaceId,
          'originName': originName,
          'originLat': IntegrityRequestSigner.formatCoordinate(originLat),
          'originLng': IntegrityRequestSigner.formatCoordinate(originLng),
          'destinationPlaceId': destinationPlaceId,
          'destinationName': destinationName,
          'destinationLat': IntegrityRequestSigner.formatCoordinate(
            destinationLat,
          ),
          'destinationLng': IntegrityRequestSigner.formatCoordinate(
            destinationLng,
          ),
          'travelMode': travelMode,
          'behindThresholdM': behindThresholdM.toString(),
        },
      );
      if (attestation != null) {
        body['integrityToken'] = attestation.integrityToken;
        body['requestHash'] = attestation.requestHash;
      }
    }
    final data = await _invoke(body);
    return (
      ride: Ride.fromJson(data['ride'] as Map<String, dynamic>),
      member: RideMember.fromJson(data['member'] as Map<String, dynamic>),
    );
  }

  Future<Ride> previewRide(String code) async {
    final data = await _invoke({'action': 'preview', 'code': code});
    return Ride.fromJson(data['ride'] as Map<String, dynamic>);
  }

  Future<void> setAvatar(String rideId, String avatarPath) async {
    await _invoke({
      'action': 'set_avatar',
      'rideId': rideId,
      'avatarPath': avatarPath,
    });
  }

  Future<RideState> joinRide(String code, String displayName) async {
    final data = await _invoke({
      'action': 'join',
      'code': code,
      'displayName': displayName,
    });
    return _stateFromJson(data);
  }

  Future<RideState> getState(String rideId) async {
    final data = await _invoke({'action': 'state', 'rideId': rideId});
    return _stateFromJson(data);
  }

  Future<EntitlementState> getEntitlementState() async {
    final data = await _invoke({'action': 'entitlement_state'});
    return entitlementStateFromJson(data);
  }

  Future<List<PlaceSuggestion>> searchPlaces(
    String input,
    String sessionToken, {
    double? biasLatitude,
    double? biasLongitude,
  }) async {
    final body = <String, dynamic>{
      'action': 'place_search',
      'input': input,
      'sessionToken': sessionToken,
    };
    if (biasLatitude != null && biasLongitude != null) {
      body['latitude'] = biasLatitude;
      body['longitude'] = biasLongitude;
    }
    final data = await _invoke(body);
    return (data['suggestions'] as List)
        .map(
          (e) => (
            placeId: (e as Map<String, dynamic>)['placeId'] as String,
            description: e['description'] as String,
          ),
        )
        .toList();
  }

  Future<PlaceDetails> getPlaceDetails(
    String placeId,
    String sessionToken,
  ) async {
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

  Future<Ride> setTravelMode(String rideId, String travelMode) async {
    final data = await _invoke({
      'action': 'set_travel_mode',
      'rideId': rideId,
      'travelMode': travelMode,
    });
    return Ride.fromJson(data['ride'] as Map<String, dynamic>);
  }

  Future<CanonicalRoute> selectRoute(
    String rideId,
    RouteCandidate candidate,
  ) async {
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

  Future<Ride> endRide(String rideId) async {
    final data = await _invoke({'action': 'end', 'rideId': rideId});
    return Ride.fromJson(data['ride'] as Map<String, dynamic>);
  }

  Future<void> leaveRide(String rideId) async {
    await _invoke({'action': 'leave', 'rideId': rideId});
  }

  Future<AccountDeletionResult> deleteAccount({
    required bool endLedRides,
  }) async {
    final data = await _invoke({
      'action': 'delete_account',
      'endLedRides': endLedRides,
    });
    return switch (data['deletion']) {
      'complete' => AccountDeletionResult.complete,
      'pending' => AccountDeletionResult.pending,
      _ => throw const ApiFailure(
        'Could not confirm account deletion. Please try again.',
      ),
    };
  }

  Future<RideEvent> createSos({
    required String rideId,
    required String eventId,
    double? latitude,
    double? longitude,
    double? accuracyM,
    double? routeProgressM,
    int? routeVersion,
  }) async {
    final data = await _invoke({
      'action': 'create_event',
      'rideId': rideId,
      'eventId': eventId,
      'type': 'sos',
      'payload': const {'severity': 'urgent'},
      'latitude': latitude,
      'longitude': longitude,
      'accuracyM': accuracyM,
      'routeProgressM': routeProgressM,
      'routeVersion': routeVersion,
    });
    return RideEvent.fromJson(data['event'] as Map<String, dynamic>);
  }

  Future<RideEvent> createMessage({
    required String rideId,
    required String eventId,
    String? presetCode,
    String? text,
  }) async {
    final data = await _invoke({
      'action': 'create_event',
      'rideId': rideId,
      'eventId': eventId,
      'type': 'groupMessage',
      'payload': {'presetCode': presetCode, 'text': text},
    });
    return RideEvent.fromJson(data['event'] as Map<String, dynamic>);
  }

  Future<({RideEvent event, RideEventAcknowledgement? acknowledgement})>
  acknowledgeEvent(
    String rideId,
    String eventId, {
    DateTime? acknowledgedAt,
  }) async {
    final data = await _invoke({
      'action': 'acknowledge_event',
      'rideId': rideId,
      'eventId': eventId,
      'acknowledgedAt': (acknowledgedAt ?? DateTime.now())
          .toUtc()
          .toIso8601String(),
    });
    return (
      event: RideEvent.fromJson(data['event'] as Map<String, dynamic>),
      acknowledgement: data['acknowledgement'] == null
          ? null
          : RideEventAcknowledgement.fromJson(
              data['acknowledgement'] as Map<String, dynamic>,
            ),
    );
  }

  Future<SosRouteSummary> getSosRouteSummary({
    required String rideId,
    required String eventId,
    required double receiverLatitude,
    required double receiverLongitude,
    required DateTime receiverRecordedAt,
  }) async {
    final data = await _invoke({
      'action': 'sos_route_summary',
      'rideId': rideId,
      'eventId': eventId,
      'receiverLatitude': receiverLatitude,
      'receiverLongitude': receiverLongitude,
      'receiverRecordedAt': receiverRecordedAt.toUtc().toIso8601String(),
    });
    return SosRouteSummary.fromJson(
      data['routeSummary'] as Map<String, dynamic>,
    );
  }

  Future<RideEvent> resolveEvent(String rideId, String eventId) async {
    final data = await _invoke({
      'action': 'resolve_event',
      'rideId': rideId,
      'eventId': eventId,
    });
    return RideEvent.fromJson(data['event'] as Map<String, dynamic>);
  }

  @override
  Future<void> publishLocation(String rideId, LiveRiderState state) async {
    await _invoke({'action': 'location', 'rideId': rideId, ...state.toJson()});
  }
}
