import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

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
import '../domain/ride_route_progress.dart';
import '../domain/route_candidate.dart';
import '../domain/route_proposal.dart';

typedef RideState = ({
  Ride ride,
  CanonicalRoute? activeRoute,
  List<RideMember> members,
  List<RideLocationSnapshot> locations,
  List<RideEvent> events,
  String myMemberId,
  RideRouteProgress? routeProgress,
});

typedef CreatedRide = ({
  Ride ride,
  RideMember member,
  CanonicalRoute? activeRoute,
});

enum CreateOperationStatus { pending, succeeded, failed }

enum ClientOperationType { create, join, start }

enum ClientOperationStatus { pending, succeeded, failed }

final class ClientOperationState {
  const ClientOperationState({
    required this.operationId,
    required this.operationType,
    required this.status,
    required this.rideId,
    required this.memberId,
    required this.errorCode,
    required this.resultAvailable,
    required this.ride,
    required this.member,
    required this.activeRoute,
  });

  final String operationId;
  final ClientOperationType operationType;
  final ClientOperationStatus status;
  final String? rideId;
  final String? memberId;
  final String? errorCode;
  final bool resultAvailable;
  final Ride? ride;
  final RideMember? member;
  final CanonicalRoute? activeRoute;
}

final class CreateOperationState {
  const CreateOperationState({
    required this.operationId,
    required this.status,
    required this.rideId,
    required this.memberId,
    required this.resultAvailable,
    this.createdRide,
  });

  final String operationId;
  final CreateOperationStatus status;
  final String? rideId;
  final String? memberId;
  final bool resultAvailable;
  final CreatedRide? createdRide;
}

typedef PlaceSuggestion = ({String placeId, String description});

typedef PlaceDetails = ({String placeId, String name, double lat, double lng});

typedef ActiveRoutePreview = ({
  int baseRouteVersion,
  PlaceDetails origin,
  PlaceDetails destination,
  List<RouteWaypoint> waypoints,
  List<RouteCandidate> candidates,
});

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
  Future<bool>? _pendingRecovery;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    final authentication = _pendingAuthentication ??= _auth
        .ensureAuthenticatedUserId();

    late final String authenticatedUserId;
    try {
      authenticatedUserId = await authentication;
    } finally {
      if (identical(_pendingAuthentication, authentication)) {
        _pendingAuthentication = null;
      }
    }

    try {
      return await _inner.invoke(body);
    } on FunctionException catch (error) {
      if (error.status != 401) rethrow;

      final recovery = _pendingRecovery ??= _auth
          .recoverRejectedAnonymousSession(authenticatedUserId);

      late final bool recovered;
      try {
        recovered = await recovery;
      } finally {
        if (identical(_pendingRecovery, recovery)) {
          _pendingRecovery = null;
        }
      }

      if (!recovered) {
        rethrow;
      }

      // Retry exactly once with the replacement anonymous session.
      return _inner.invoke(body);
    }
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
    routeProgress: data['routeProgress'] == null
        ? null
        : RideRouteProgress.fromJson(
            data['routeProgress'] as Map<String, dynamic>,
          ),
  );

  Future<CreatedRide> createRide({
    required String operationId,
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
    RouteCandidate? selectedRoute,
  }) async {
    final body = <String, dynamic>{
      'action': 'create',
      'operationId': operationId,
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
      if (selectedRoute != null) 'selectedRoute': selectedRoute.toJson(),
    };
    final signer = integritySigner;
    final userId = currentUserId?.call();
    if (signer != null && userId != null) {
      final attestation = await signer.attest(
        operation: 'create',
        userId: userId,
        fields: {
          'operationId': operationId,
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
          'selectedRouteToken': selectedRoute?.routeToken ?? '',
          'selectedRoutePolyline': selectedRoute?.encodedPolyline ?? '',
          'selectedRouteDistanceM': selectedRoute?.distanceM.toString() ?? '',
          'selectedRouteDurationS': selectedRoute?.durationS.toString() ?? '',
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
      activeRoute: data['activeRoute'] == null
          ? null
          : CanonicalRoute.fromJson(
              data['activeRoute'] as Map<String, dynamic>,
            ),
    );
  }

  Future<CreateOperationState> recoverCreateOperation(
    String operationId,
  ) async {
    final data = await _invoke({
      'action': 'create_operation_state',
      'operationId': operationId,
    });
    final status = CreateOperationStatus.values.byName(
      data['status'] as String,
    );
    final resultAvailable = data['resultAvailable'] == true;
    return CreateOperationState(
      operationId: data['operationId'] as String,
      status: status,
      rideId: data['rideId'] as String?,
      memberId: data['memberId'] as String?,
      resultAvailable: resultAvailable,
      createdRide: resultAvailable
          ? (
              ride: Ride.fromJson(data['ride'] as Map<String, dynamic>),
              member: RideMember.fromJson(
                data['member'] as Map<String, dynamic>,
              ),
              activeRoute: data['activeRoute'] == null
                  ? null
                  : CanonicalRoute.fromJson(
                      data['activeRoute'] as Map<String, dynamic>,
                    ),
            )
          : null,
    );
  }

  Future<ClientOperationState> recoverOperation(
    String operationId,
    ClientOperationType operationType,
  ) async {
    final data = await _invoke({
      'action': 'operation_state',
      'operationId': operationId,
      'operationType': operationType.name,
    });
    return ClientOperationState(
      operationId: data['operationId'] as String,
      operationType: ClientOperationType.values.byName(
        data['operationType'] as String,
      ),
      status: ClientOperationStatus.values.byName(data['status'] as String),
      rideId: data['rideId'] as String?,
      memberId: data['memberId'] as String?,
      errorCode: data['errorCode'] as String?,
      resultAvailable: data['resultAvailable'] == true,
      ride: data['ride'] == null
          ? null
          : Ride.fromJson(data['ride'] as Map<String, dynamic>),
      member: data['member'] == null
          ? null
          : RideMember.fromJson(data['member'] as Map<String, dynamic>),
      activeRoute: data['activeRoute'] == null
          ? null
          : CanonicalRoute.fromJson(
              data['activeRoute'] as Map<String, dynamic>,
            ),
    );
  }

  Future<Ride> updateRideDetails({
    required String rideId,
    required String originPlaceId,
    required String originName,
    required double originLat,
    required double originLng,
    required String destinationPlaceId,
    required String destinationName,
    required double destinationLat,
    required double destinationLng,
  }) async {
    final data = await _invoke({
      'action': 'update_ride_details',
      'rideId': rideId,
      'originPlaceId': originPlaceId,
      'originName': originName,
      'originLat': originLat,
      'originLng': originLng,
      'destinationPlaceId': destinationPlaceId,
      'destinationName': destinationName,
      'destinationLat': destinationLat,
      'destinationLng': destinationLng,
    });

    return Ride.fromJson(data['ride'] as Map<String, dynamic>);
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

  Future<RideState> joinRide(
    String code,
    String displayName, {
    String? operationId,
  }) async {
    final body = <String, dynamic>{
      'action': 'join',
      'code': code,
      'displayName': displayName,
    };
    if (operationId != null) body['operationId'] = operationId;
    final data = await _invoke(body);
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

  Future<List<PlaceDetails>> searchPlacesAlongRoute({
    required String rideId,
    required int expectedRouteVersion,
    required String input,
    required double originLat,
    required double originLng,
  }) async {
    final data = await _invoke({
      'action': 'along_route_search',
      'rideId': rideId,
      'expectedRouteVersion': expectedRouteVersion,
      'input': input,
      'originLat': originLat,
      'originLng': originLng,
    });
    if (data['baseRouteVersion'] != expectedRouteVersion) {
      throw ApiFailure.fromBackendCode('route_version_mismatch');
    }
    return (data['places'] as List)
        .take(5)
        .map((value) {
          final place = Map<String, dynamic>.from(value as Map);
          return (
            placeId: place['placeId'] as String,
            name: place['name'] as String,
            lat: (place['lat'] as num).toDouble(),
            lng: (place['lng'] as num).toDouble(),
          );
        })
        .toList(growable: false);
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

  Future<List<RouteCandidate>> getRouteOptions(
    String rideId, {
    List<RouteWaypoint> waypoints = const [],
    int? expectedRouteVersion,
  }) async {
    final data = await _invoke({
      'action': 'route_options',
      'rideId': rideId,
      'expectedRouteVersion': ?expectedRouteVersion,
      'waypoints': waypoints.map((waypoint) => waypoint.toJson()).toList(),
    });
    return (data['candidates'] as List)
        .map((e) => RouteCandidate.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<ActiveRoutePreview> previewActiveRoute({
    required String rideId,
    required int expectedRouteVersion,
    int? expectedStopIndex,
    required double originLat,
    required double originLng,
    String? destinationPlaceId,
    String? destinationSessionToken,
    List<RouteWaypoint> waypoints = const [],
  }) async {
    if ((destinationPlaceId == null) != (destinationSessionToken == null)) {
      throw const FormatException('Destination selection is incomplete');
    }
    final data = await _invoke({
      'action': 'active_route_options',
      'rideId': rideId,
      'expectedRouteVersion': expectedRouteVersion,
      'expectedStopIndex': ?expectedStopIndex,
      'originLat': originLat,
      'originLng': originLng,
      'destinationPlaceId': ?destinationPlaceId,
      'destinationSessionToken': ?destinationSessionToken,
      'waypoints': waypoints.map((waypoint) => waypoint.toJson()).toList(),
    });
    PlaceDetails parsePlace(Object? value) {
      final place = Map<String, dynamic>.from(value! as Map);
      return (
        placeId: place['placeId'] as String,
        name: place['name'] as String,
        lat: (place['lat'] as num).toDouble(),
        lng: (place['lng'] as num).toDouble(),
      );
    }

    return (
      baseRouteVersion: data['baseRouteVersion'] as int,
      origin: parsePlace(data['origin']),
      destination: parsePlace(data['destination']),
      waypoints: ((data['waypoints'] as List?) ?? const [])
          .map((value) => RouteWaypoint.fromJson(value as Map<String, dynamic>))
          .toList(growable: false),
      candidates: (data['candidates'] as List)
          .map(
            (value) => RouteCandidate.fromJson(value as Map<String, dynamic>),
          )
          .toList(growable: false),
    );
  }

  Future<List<RouteCandidate>> previewRouteOptions({
    required String originPlaceId,
    required String originName,
    required double originLat,
    required double originLng,
    required String destinationPlaceId,
    required String destinationName,
    required double destinationLat,
    required double destinationLng,
    required String travelMode,
    List<RouteWaypoint> waypoints = const [],
  }) async {
    final data = await _invoke({
      'action': 'route_preview',
      'originPlaceId': originPlaceId,
      'originName': originName,
      'originLat': originLat,
      'originLng': originLng,
      'destinationPlaceId': destinationPlaceId,
      'destinationName': destinationName,
      'destinationLat': destinationLat,
      'destinationLng': destinationLng,
      'travelMode': travelMode,
      'waypoints': waypoints.map((waypoint) => waypoint.toJson()).toList(),
    });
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
    RouteCandidate candidate, {
    List<RouteWaypoint> waypoints = const [],
    int? expectedRouteVersion,
  }) async {
    final data = await _invoke({
      'action': 'select_route',
      'rideId': rideId,
      'expectedRouteVersion': ?expectedRouteVersion,
      'candidate': candidate.toJson(),
      'waypoints': waypoints.map((waypoint) => waypoint.toJson()).toList(),
    });
    return CanonicalRoute.fromJson(data['activeRoute'] as Map<String, dynamic>);
  }

  Future<RouteProposal> proposeRoute({
    required String rideId,
    required String proposalId,
    required int expectedRouteVersion,
    required RouteProposalKind kind,
    required String placeId,
    required String sessionToken,
    RouteWaypoint? stopPlan,
  }) async {
    if (kind == RouteProposalKind.alongRouteStop &&
        stopPlan != null &&
        stopPlan.placeId != placeId) {
      throw const ApiFailure('Invalid stop request.', code: 'invalid_proposal');
    }
    final body = <String, Object?>{
      'action': 'propose_route',
      'rideId': rideId,
      'proposalId': proposalId,
      'expectedRouteVersion': expectedRouteVersion,
      'kind': kind.wireName,
      'placeId': placeId,
      'sessionToken': sessionToken,
      if (kind == RouteProposalKind.alongRouteStop && stopPlan != null)
        'stopPlan': {
          'category': stopPlan.category.name,
          'dwellS': stopPlan.dwellS,
          'notes': stopPlan.notes,
        },
    };
    final data = await _invoke(body);
    return RouteProposal.fromJson(
      Map<String, dynamic>.from(data['proposal'] as Map),
    );
  }

  Future<List<RouteProposal>> listRouteProposals(String rideId) async {
    final data = await _invoke({
      'action': 'list_route_proposals',
      'rideId': rideId,
    });
    return (data['proposals'] as List)
        .map(
          (value) =>
              RouteProposal.fromJson(Map<String, dynamic>.from(value as Map)),
        )
        .toList(growable: false);
  }

  Future<ActiveRoutePreview> previewRouteProposal({
    required String rideId,
    required String proposalId,
    required double originLat,
    required double originLng,
  }) async {
    final data = await _invoke({
      'action': 'preview_route_proposal',
      'rideId': rideId,
      'proposalId': proposalId,
      'originLat': originLat,
      'originLng': originLng,
    });
    PlaceDetails place(Object? value) {
      final fields = Map<String, dynamic>.from(value as Map);
      return (
        placeId: fields['placeId'] as String,
        name: fields['name'] as String,
        lat: (fields['lat'] as num).toDouble(),
        lng: (fields['lng'] as num).toDouble(),
      );
    }

    return (
      baseRouteVersion: data['baseRouteVersion'] as int,
      origin: place(data['origin']),
      destination: place(data['destination']),
      waypoints: (data['waypoints'] as List)
          .map(
            (value) =>
                RouteWaypoint.fromJson(Map<String, dynamic>.from(value as Map)),
          )
          .toList(),
      candidates: (data['candidates'] as List)
          .map(
            (value) => RouteCandidate.fromJson(
              Map<String, dynamic>.from(value as Map),
            ),
          )
          .toList(),
    );
  }

  Future<RouteProposal> resolveRouteProposal({
    required String rideId,
    required String proposalId,
    required String resolution,
  }) async {
    final data = await _invoke({
      'action': 'resolve_route_proposal',
      'rideId': rideId,
      'proposalId': proposalId,
      'resolution': resolution,
    });
    return RouteProposal.fromJson(
      Map<String, dynamic>.from(data['proposal'] as Map),
    );
  }

  Future<CanonicalRoute> approveRouteProposal({
    required String rideId,
    required String proposalId,
    required double originLat,
    required double originLng,
    required RouteCandidate candidate,
  }) async {
    final data = await _invoke({
      'action': 'approve_route_proposal',
      'rideId': rideId,
      'proposalId': proposalId,
      'originLat': originLat,
      'originLng': originLng,
      'candidate': candidate.toJson(),
    });
    return CanonicalRoute.fromJson(
      Map<String, dynamic>.from(data['activeRoute'] as Map),
    );
  }

  Future<CanonicalRoute> replaceActiveRoute({
    required String rideId,
    required int expectedRouteVersion,
    required String operationId,
    required double originLat,
    required double originLng,
    PlaceDetails? destination,
    List<RouteWaypoint> waypoints = const [],
    required RouteCandidate candidate,
  }) async {
    final data = await _invoke({
      'action': 'replace_active_route',
      'rideId': rideId,
      'expectedRouteVersion': expectedRouteVersion,
      'operationId': operationId,
      'originLat': originLat,
      'originLng': originLng,
      if (destination != null)
        'destination': {
          'placeId': destination.placeId,
          'name': destination.name,
          'lat': destination.lat,
          'lng': destination.lng,
        },
      'waypoints': waypoints.map((waypoint) => waypoint.toJson()).toList(),
      'candidate': candidate.toJson(),
    });
    return CanonicalRoute.fromJson(data['activeRoute'] as Map<String, dynamic>);
  }

  Future<RideRouteProgress> updateRouteProgress({
    required String rideId,
    required int routeVersion,
    required int stopIndex,
    required RideRouteProgressAction progressAction,
    required String operationId,
  }) async {
    final action = progressAction.name;
    final hashInput = jsonEncode({
      'action': 'route_progress',
      'rideId': rideId,
      'routeVersion': routeVersion,
      'stopIndex': stopIndex,
      'progressAction': action,
    });
    final requestHash = sha256.convert(utf8.encode(hashInput)).toString();
    final data = await _invoke({
      'action': 'route_progress',
      'rideId': rideId,
      'routeVersion': routeVersion,
      'stopIndex': stopIndex,
      'progressAction': action,
      'operationId': operationId,
      'requestHash': requestHash,
    });
    return RideRouteProgress.fromJson(data['progress'] as Map<String, dynamic>);
  }

  Future<Ride> startRide(String rideId, {String? operationId}) async {
    final data = await _invoke({
      'action': 'start',
      'rideId': rideId,
      'operationId': ?operationId,
    });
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

  Future<SosRouteSummary?> getSosRouteSummary({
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
    final summary = data['routeSummary'];
    return summary == null
        ? null
        : SosRouteSummary.fromJson(summary as Map<String, dynamic>);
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
