import 'dart:async';
import 'dart:math';

import '../../../core/api/api_failure.dart';
import '../../navigation/application/current_location_provider.dart';
import '../../rides/application/ride_session_controller.dart';
import '../../rides/data/ride_api.dart';
import '../../rides/domain/canonical_route.dart';
import '../../rides/domain/route_candidate.dart';
import '../../rides/domain/route_proposal.dart';
import '../../rides/domain/ride_route_progress.dart';
import '../../rides/domain/ride_join_link.dart';
import '../data/car_recent_destination_store.dart';
import '../domain/car_prepared_operation.dart';
import '../domain/car_runtime_contract.dart';
import 'car_phone_setup_gate.dart';
import 'car_prepared_operation_controller.dart';

abstract interface class CarDirectOperationEndpoint {
  Future<CarRuntimeResponse> execute(CarRuntimeCommand command);
  void handleAuthStateChanged();
}

bool canShareCarJoinQr({
  required RideSessionStatus sessionStatus,
  required String rideStatus,
  required bool isLeader,
  required String? routeProgressStatus,
  required int arrivedMembers,
  required int activeMembers,
}) {
  if (!isLeader) return false;
  if (sessionStatus == RideSessionStatus.waitingRoom &&
      rideStatus == 'waiting') {
    return true;
  }
  return sessionStatus == RideSessionStatus.activeRide &&
      rideStatus == 'active' &&
      routeProgressStatus == 'waiting' &&
      activeMembers > 0 &&
      arrivedMembers >= activeMembers;
}

final class CarDirectOperationController implements CarDirectOperationEndpoint {
  CarDirectOperationController({
    required this.rideApi,
    required this.sessionController,
    required this.preparedOperationController,
    required this.currentLocationProvider,
    required this.phoneSetupGate,
    required this.recentDestinationStore,
    required this.currentUserId,
    this.currentProfileDisplayName,
    Random? random,
  }) : _random = random ?? Random.secure();

  static const _maximumResults = 5;
  static const _travelMode = 'TWO_WHEELER';

  final RideApi rideApi;
  final RideSessionController sessionController;
  final CarPreparedOperationController preparedOperationController;
  final CurrentLocationProvider currentLocationProvider;
  final CarPhoneSetupReadinessGate phoneSetupGate;
  final CarRecentDestinationStore recentDestinationStore;
  final String? Function() currentUserId;
  final String? Function()? currentProfileDisplayName;
  final Random _random;
  final Map<String, _PlaceSelection> _placeSelections = {};
  final Map<String, _RouteSelection> _routeSelections = {};
  final Map<String, ({_PlaceSelection place, _ActiveRouteSnapshot snapshot})>
  _activePlaceSelections = {};
  final Map<String, _ActiveRouteSelection> _activeRouteSelections = {};
  final Map<String, ({PlaceDetails place, _ActiveRouteSnapshot snapshot})>
  _activeStopSelections = {};
  final Map<
    String,
    ({
      String rideId,
      String userId,
      int routeVersion,
      List<RouteWaypoint> waypoints,
      RouteCandidate candidate,
    })
  >
  _waitingRouteSelections = {};
  final Map<
    String,
    ({
      String rideId,
      String userId,
      int routeVersion,
      String placeId,
      String sessionToken,
    })
  >
  _waitingPlaceSelections = {};
  String? _placesSessionToken;
  final Map<
    String,
    ({
      String rideId,
      String userId,
      int version,
      String placeId,
      String token,
      RouteProposalKind kind,
    })
  >
  _proposalPlaces = {};
  final Map<String, _ProposalRouteSelection> _proposalRoutes = {};
  String? _activePlacesSessionToken;
  _SelectedOrigin? _selectedOrigin;
  int _selectionRevision = 0;

  @override
  Future<CarRuntimeResponse> execute(CarRuntimeCommand command) async {
    try {
      if (command.type == CarRuntimeCommandType.selectRoute ||
          command.type == CarRuntimeCommandType.previewJoin) {
        if (!_canPrepareNewRide) {
          return _failure(command, 'action_not_available', retryable: false);
        }
        await preparedOperationController.expireIfNeeded();
        final prepared = preparedOperationController.record;
        if (prepared?.handoff != null || prepared?.execution != null) {
          return _failure(command, 'operation_in_progress', retryable: true);
        }
      }
      return switch (command.type) {
        CarRuntimeCommandType.searchProposalPlaces =>
          await _searchProposalPlaces(command),
        CarRuntimeCommandType.proposeRoute => await _proposeRoute(command),
        CarRuntimeCommandType.listRouteProposals => await _listProposals(
          command,
        ),
        CarRuntimeCommandType.previewRouteProposal => await _previewProposal(
          command,
        ),
        CarRuntimeCommandType.resolveRouteProposal => await _resolveProposal(
          command,
        ),
        CarRuntimeCommandType.approveRouteProposal => await _approveProposal(
          command,
        ),
        CarRuntimeCommandType.searchPlaces => await _searchPlaces(command),
        CarRuntimeCommandType.recentDestinations => await _recentDestinations(
          command,
        ),
        CarRuntimeCommandType.selectOrigin => await _selectOrigin(command),
        CarRuntimeCommandType.selectDestination => await _selectDestination(
          command,
        ),
        CarRuntimeCommandType.selectRoute => await _selectRoute(command),
        CarRuntimeCommandType.previewJoin => await _previewJoin(command),
        CarRuntimeCommandType.getJoinQr => await _getJoinQr(command),
        CarRuntimeCommandType.searchActiveRoutePlaces =>
          await _searchActiveRoutePlaces(command),
        CarRuntimeCommandType.searchAlongRoutePlaces =>
          await _searchAlongRoutePlaces(command),
        CarRuntimeCommandType.previewActiveRouteForStop =>
          await _previewActiveRouteForStop(command),
        CarRuntimeCommandType.previewActiveStopPlanEdit =>
          await _previewActiveStopPlanEdit(command),
        CarRuntimeCommandType.previewWaitingRouteEdit =>
          await _previewWaitingRouteEdit(command),
        CarRuntimeCommandType.selectWaitingRoute => await _selectWaitingRoute(
          command,
        ),
        CarRuntimeCommandType.searchWaitingStopPlaces =>
          await _searchWaitingStopPlaces(command),
        CarRuntimeCommandType.previewWaitingStop => await _previewWaitingStop(
          command,
        ),
        CarRuntimeCommandType.previewActiveRoute =>
          await _makeActiveRoutePreview(command),
        CarRuntimeCommandType.previewActiveRouteForDestination =>
          await _previewActiveRouteForDestination(command),
        CarRuntimeCommandType.replaceActiveRoute => await _replaceActiveRoute(
          command,
        ),
        _ => _failure(command, 'unsupported_command', retryable: false),
      };
    } on ApiFailure catch (error) {
      return _failure(
        command,
        error.code ?? 'operation_failed',
        retryable: !_nonRetryableErrors.contains(error.code),
      );
    } on CurrentLocationException catch (error) {
      final code = error.message == 'phone_setup_required'
          ? 'phone_setup_required'
          : 'location_unavailable';
      return _failure(command, code, retryable: code != 'phone_setup_required');
    } on FormatException {
      return _failure(command, 'invalid_payload', retryable: false);
    } on Object {
      return _failure(command, 'operation_failed', retryable: true);
    }
  }

  static const _nonRetryableErrors = {
    'proposal_not_found',
    'proposal_not_pending',
    'proposal_expired',
    'proposal_owner_only',
    'proposal_payload_mismatch',
    'auth_required',
    'invalid_code',
    'ride_not_found',
    'ride_ended',
    'route_required',
    'route_invalid',
    'route_candidate_required',
    'route_proof_unavailable',
    'route_version_mismatch',
    'stop_progress_changed',
    'stop_waiting',
    'leader_only',
    'not_a_member',
    'ride_not_active',
    'operation_id_conflict',
    'draft_changed',
    'place_required',
  };
  Future<CarRuntimeResponse> _searchPlaces(CarRuntimeCommand command) async {
    final userId = currentUserId();
    if (userId == null) {
      return _failure(command, 'auth_required', retryable: false);
    }
    _clearSelections();
    final revision = _selectionRevision;
    final sessionToken = _placesSessionToken ??= _newId();
    final suggestions = await rideApi.searchPlaces(
      command.payload['query']! as String,
      sessionToken,
    );
    if (revision != _selectionRevision || currentUserId() != userId) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final suggestion in suggestions.take(_maximumResults)) {
      final selectionId = _newId();
      _placeSelections[selectionId] = _PlaceSelection(
        placeId: suggestion.placeId,
        sessionToken: sessionToken,
      );
      items.add({'id': selectionId, 'title': suggestion.description});
    }
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'items': items},
    );
  }

  Future<CarRuntimeResponse> _recentDestinations(
    CarRuntimeCommand command,
  ) async {
    final userId = currentUserId();
    if (userId == null) {
      return _failure(command, 'auth_required', retryable: false);
    }
    _clearSelections();
    final revision = _selectionRevision;
    final destinations = await recentDestinationStore.read(userId);
    if (revision != _selectionRevision || currentUserId() != userId) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final destination in destinations.take(_maximumResults)) {
      final selectionId = _newId();
      _placeSelections[selectionId] = _PlaceSelection(
        placeId: destination.placeId,
        sessionToken: _newId(),
      );
      items.add({'id': selectionId, 'title': destination.name});
    }
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'items': items},
    );
  }

  Future<CarRuntimeResponse> _selectOrigin(CarRuntimeCommand command) async {
    final selectionId = command.payload['selectionId']! as String;
    if (selectionId == 'current-location') {
      _selectedOrigin = null;
      _placesSessionToken = null;
      return CarRuntimeResponse.success(
        operationId: command.operationId,
        data: const {'originName': 'Current location'},
      );
    }
    final selection = _placeSelections.remove(selectionId);
    if (selection == null) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final userId = currentUserId();
    if (userId == null) {
      return _failure(command, 'auth_required', retryable: false);
    }
    final revision = ++_selectionRevision;
    final origin = await rideApi.getPlaceDetails(
      selection.placeId,
      selection.sessionToken,
    );
    if (revision != _selectionRevision || currentUserId() != userId) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    _selectedOrigin = _SelectedOrigin(
      placeId: origin.placeId,
      name: origin.name,
      latitude: origin.lat,
      longitude: origin.lng,
    );
    _placesSessionToken = null;
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'originName': origin.name},
    );
  }

  Future<CarRuntimeResponse> _selectDestination(
    CarRuntimeCommand command,
  ) async {
    final selectionId = command.payload['selectionId']! as String;
    final selection = _placeSelections.remove(selectionId);
    if (selection == null) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final userId = currentUserId();
    if (userId == null) {
      return _failure(command, 'auth_required', retryable: false);
    }
    final revision = ++_selectionRevision;
    _routeSelections.clear();
    final selectedOrigin = _selectedOrigin;
    if (selectedOrigin == null) {
      final readiness = await phoneSetupGate.readinessFor(
        CarPhoneSetupOperation.createRide,
        usesCurrentLocation: true,
      );
      if (!readiness.allowed) {
        return _failure(command, 'phone_setup_required', retryable: false);
      }
    }
    final destination = await rideApi.getPlaceDetails(
      selection.placeId,
      selection.sessionToken,
    );
    final origin = selectedOrigin == null
        ? await currentLocationProvider.getCurrentLocation()
        : DeviceLocation(
            latitude: selectedOrigin.latitude,
            longitude: selectedOrigin.longitude,
          );
    if (!_validCoordinates(origin.latitude, origin.longitude)) {
      return _failure(command, 'location_unavailable', retryable: true);
    }
    final candidates = await rideApi.previewRouteOptions(
      originPlaceId: selectedOrigin?.placeId ?? '',
      originName: selectedOrigin?.name ?? 'Current location',
      originLat: origin.latitude,
      originLng: origin.longitude,
      destinationPlaceId: destination.placeId,
      destinationName: destination.name,
      destinationLat: destination.lat,
      destinationLng: destination.lng,
      travelMode: _travelMode,
    );
    if (revision != _selectionRevision || currentUserId() != userId) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final candidate in candidates.take(_maximumResults)) {
      final routeSelectionId = _newId();
      _routeSelections[routeSelectionId] = _RouteSelection(
        destinationPlaceId: destination.placeId,
        destinationName: destination.name,
        destinationLatitude: destination.lat,
        destinationLongitude: destination.lng,
        originPlaceId: selectedOrigin?.placeId ?? '',
        originName: selectedOrigin?.name ?? 'Current location',
        originLatitude: origin.latitude,
        originLongitude: origin.longitude,
        candidate: candidate,
      );
      items.add({
        'id': routeSelectionId,
        'title':
            '${_durationLabel(candidate.durationS)} - '
            '${_distanceLabel(candidate.distanceM)}',
        'durationS': candidate.durationS,
        'distanceM': candidate.distanceM,
        'encodedPolyline': candidate.encodedPolyline,
      });
    }
    _placesSessionToken = null;
    _selectedOrigin = null;
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'items': items},
    );
  }

  Future<CarRuntimeResponse> _selectRoute(CarRuntimeCommand command) async {
    final selectionId = command.payload['selectionId']! as String;
    final selection = _routeSelections.remove(selectionId);
    if (selection == null) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final userId = currentUserId();
    if (userId == null) {
      return _failure(command, 'auth_required', retryable: false);
    }
    final displayName = _displayNameFor(command);
    await preparedOperationController.validateCreateDraft(
      draftId: command.operationId,
      revision: 0,
      payload: {
        'displayName': displayName,
        'originPlaceId': selection.originPlaceId,
        'originName': selection.originName,
        'originLat': selection.originLatitude,
        'originLng': selection.originLongitude,
        'destinationPlaceId': selection.destinationPlaceId,
        'destinationName': selection.destinationName,
        'destinationLat': selection.destinationLatitude,
        'destinationLng': selection.destinationLongitude,
        'travelMode': _travelMode,
        'behindThresholdM': 800,
      },
      selectedRoute: selection.candidate,
      summary: CarPreparedSummary(
        title: 'Create ride',
        primaryText: '${selection.originName} to ${selection.destinationName}',
        secondaryText:
            '${_durationLabel(selection.candidate.durationS)} - '
            '${_distanceLabel(selection.candidate.distanceM)}',
      ),
    );
    if (!_canPrepareNewRide) {
      return _failure(command, 'action_not_available', retryable: false);
    }
    await preparedOperationController.handoffToCar(
      expectedDraftId: command.operationId,
      expectedRevision: 0,
    );
    try {
      await recentDestinationStore.save(
        userId,
        CarRecentDestination(
          placeId: selection.destinationPlaceId,
          name: selection.destinationName,
        ),
      );
    } on Object {
      // Recent destinations are a convenience and cannot block a valid handoff.
    }
    _clearSelections();
    return CarRuntimeResponse.success(operationId: command.operationId);
  }

  Future<CarRuntimeResponse> _previewJoin(CarRuntimeCommand command) async {
    if (currentUserId() == null) {
      return _failure(command, 'auth_required', retryable: false);
    }
    _clearSelections();
    final code = command.payload['code']! as String;
    final displayName = _displayNameFor(command);
    final ride = await preparedOperationController.validateJoinDraft(
      draftId: command.operationId,
      revision: 0,
      payload: {'code': code, 'displayName': displayName},
    );
    if (!_canPrepareNewRide) {
      return _failure(command, 'action_not_available', retryable: false);
    }
    await preparedOperationController.handoffToCar(
      expectedDraftId: command.operationId,
      expectedRevision: 0,
    );
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {
        'rideStatus': ride.status,
        'originName': ride.originName,
        'destinationName': ride.destinationName,
      },
    );
  }

  Future<CarRuntimeResponse> _getJoinQr(CarRuntimeCommand command) async {
    final state = sessionController.state;
    final ride = state.ride;
    final member = state.members
        .where((value) => value.id == state.myMemberId)
        .firstOrNull;
    if (ride == null || member == null || !member.isLeader) {
      return _failure(command, 'leader_only', retryable: false);
    }
    final arrivedMembers = state.routeProgress?.arrivedMemberIds.length ?? 0;
    if (!canShareCarJoinQr(
      sessionStatus: state.status,
      rideStatus: ride.status,
      isLeader: member.isLeader,
      routeProgressStatus: state.routeProgress?.status.name,
      arrivedMembers: arrivedMembers,
      activeMembers: state.members.length,
    )) {
      return _failure(command, 'action_not_available', retryable: false);
    }
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {
        'joinCode': ride.code,
        'shareUrl': RideJoinLink.shareUrl(ride.code),
        'qrModules': RideJoinLink.qrModules(ride.code),
      },
    );
  }

  Future<CarRuntimeResponse> _searchActiveRoutePlaces(
    CarRuntimeCommand command,
  ) async {
    if (!_isCurrentLeader()) {
      return _failure(command, 'leader_only', retryable: false);
    }
    final userId = currentUserId();
    final rideId = sessionController.state.ride?.id;
    final snapshot = _captureActiveRouteSnapshot();
    if (snapshot == null) {
      return _failure(command, 'route_required', retryable: false);
    }
    final revision = ++_selectionRevision;
    _activePlaceSelections.clear();
    _activeStopSelections.clear();
    _activeRouteSelections.clear();
    final sessionToken = _activePlacesSessionToken ??= _newId();
    final suggestions = await rideApi.searchPlaces(
      command.payload['query']! as String,
      sessionToken,
    );
    if (revision != _selectionRevision ||
        currentUserId() != userId ||
        sessionController.state.ride?.id != rideId ||
        !_isCurrentLeader()) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final suggestion in suggestions.take(_maximumResults)) {
      final selectionId = _newId();
      _activePlaceSelections[selectionId] = (
        place: _PlaceSelection(
          placeId: suggestion.placeId,
          sessionToken: sessionToken,
        ),
        snapshot: snapshot,
      );
      items.add({'id': selectionId, 'title': suggestion.description});
    }
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'items': items},
    );
  }

  bool _isCurrentMember() =>
      currentUserId() != null &&
      sessionController.state.status == RideSessionStatus.activeRide &&
      sessionController.state.members.any(
        (member) =>
            member.id == sessionController.state.myMemberId &&
            member.userId == currentUserId(),
      );

  Future<CarRuntimeResponse> _searchProposalPlaces(
    CarRuntimeCommand command,
  ) async {
    if (!_isCurrentMember()) {
      return _failure(command, 'not_a_member', retryable: false);
    }
    final state = sessionController.state;
    final rideId = state.ride!.id;
    final version = state.activeRoute!.version;
    final userId = currentUserId()!;
    final kind = command.payload['kind'] == 'destination'
        ? RouteProposalKind.destination
        : RouteProposalKind.alongRouteStop;
    _clearSelections();
    final revision = _selectionRevision;
    final token = _newId();
    List<PlaceSuggestion> suggestions;
    if (kind == RouteProposalKind.destination) {
      suggestions = await rideApi.searchPlaces(
        command.payload['query']! as String,
        token,
      );
    } else {
      final readiness = await phoneSetupGate.readinessFor(
        CarPhoneSetupOperation.navigation,
      );
      if (!readiness.allowed) {
        return _failure(command, 'phone_setup_required', retryable: false);
      }
      final origin = await currentLocationProvider.getCurrentLocation();
      final places = await rideApi.searchPlacesAlongRoute(
        rideId: rideId,
        expectedRouteVersion: version,
        input: command.payload['query']! as String,
        originLat: origin.latitude,
        originLng: origin.longitude,
      );
      suggestions = places
          .map((place) => (placeId: place.placeId, description: place.name))
          .toList();
    }
    if (revision != _selectionRevision ||
        !_isCurrentMember() ||
        currentUserId() != userId ||
        sessionController.state.ride?.id != rideId ||
        sessionController.state.activeRoute?.version != version) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final suggestion in suggestions.take(5)) {
      final id = _newId();
      _proposalPlaces[id] = (
        rideId: rideId,
        userId: userId,
        version: version,
        placeId: suggestion.placeId,
        token: token,
        kind: kind,
      );
      items.add({'id': id, 'title': suggestion.description});
    }
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'items': items},
    );
  }

  Future<CarRuntimeResponse> _proposeRoute(CarRuntimeCommand command) async {
    final selection = _proposalPlaces[command.payload['selectionId']];
    if (selection == null ||
        !_isCurrentMember() ||
        currentUserId() != selection.userId ||
        sessionController.state.ride?.id != selection.rideId ||
        sessionController.state.activeRoute?.version != selection.version) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final proposal = await sessionController.proposeRoute(
      kind: selection.kind,
      placeId: selection.placeId,
      sessionToken: selection.token,
      proposalId: command.operationId,
    );
    _proposalPlaces.remove(command.payload['selectionId']);
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'proposalId': proposal.id, 'status': proposal.status.name},
    );
  }

  Future<CarRuntimeResponse> _listProposals(CarRuntimeCommand command) async {
    if (!_isCurrentMember()) {
      return _failure(command, 'not_a_member', retryable: false);
    }
    final rideId = sessionController.state.ride!.id;
    final proposals = await rideApi.listRouteProposals(rideId);
    if (!_isCurrentMember() || sessionController.state.ride?.id != rideId) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final ordered = [
      ...proposals.where((proposal) => proposal.isPendingAt(DateTime.now())),
      ...proposals.where((proposal) => !proposal.isPendingAt(DateTime.now())),
    ];
    final start = (command.payload['page']! as int) * 4;
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {
        'items': ordered
            .skip(start)
            .take(4)
            .map(
              (proposal) => <String, Object?>{
                'id': proposal.id,
                'title': proposal.place.name,
                'subtitle':
                    '${proposal.proposerName} - ${proposal.status.name}',
                'pending': proposal.isPendingAt(DateTime.now()),
                'own':
                    proposal.proposerMemberId ==
                    sessionController.state.myMemberId,
              },
            )
            .toList(),
        'hasNext': ordered.length > start + 4,
      },
    );
  }

  Future<CarRuntimeResponse> _previewProposal(CarRuntimeCommand command) async {
    if (!_isCurrentLeader()) {
      return _failure(command, 'leader_only', retryable: false);
    }
    final rideId = sessionController.state.ride!.id;
    final userId = currentUserId()!;
    final memberId = sessionController.state.myMemberId!;
    final snapshot = _captureActiveRouteSnapshot();
    if (snapshot == null) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final stopError = _stopSnapshotError(snapshot, hasProposedStops: false);
    if (stopError != null) {
      return _failure(command, stopError, retryable: false);
    }
    _clearSelections();
    final revision = _selectionRevision;
    final readiness = await phoneSetupGate.readinessFor(
      CarPhoneSetupOperation.navigation,
    );
    if (!readiness.allowed) {
      return _failure(command, 'phone_setup_required', retryable: false);
    }
    final origin = await currentLocationProvider.getCurrentLocation();
    final proposalId = command.payload['proposalId']! as String;
    final preview = await rideApi.previewRouteProposal(
      rideId: rideId,
      proposalId: proposalId,
      originLat: origin.latitude,
      originLng: origin.longitude,
    );
    final currentStopError = _stopSnapshotError(
      snapshot,
      hasProposedStops: preview.waypoints.isNotEmpty,
    );
    if (currentStopError != null) {
      return _failure(command, currentStopError, retryable: false);
    }
    if (revision != _selectionRevision ||
        !_isCurrentLeader() ||
        currentUserId() != userId ||
        sessionController.state.myMemberId != memberId ||
        sessionController.state.ride?.id != rideId ||
        sessionController.state.activeRoute?.version !=
            preview.baseRouteVersion ||
        snapshot.routeVersion != preview.baseRouteVersion) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final candidate in preview.candidates.take(5)) {
      final id = _newId();
      _proposalRoutes[id] = _ProposalRouteSelection(
        rideId: rideId,
        userId: userId,
        memberId: memberId,
        proposalId: proposalId,
        origin: origin,
        candidate: candidate,
        snapshot: snapshot,
        hasProposedStops: preview.waypoints.isNotEmpty,
      );
      items.add({
        'id': id,
        'title':
            '${_durationLabel(candidate.durationS)} - ${_distanceLabel(candidate.distanceM)}',
        'durationS': candidate.durationS,
        'distanceM': candidate.distanceM,
        'encodedPolyline': candidate.encodedPolyline,
      });
    }
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {
        'items': items,
        'destinationName': preview.destination.name,
        'waypointNames': preview.waypoints.map((stop) => stop.name).toList(),
      },
    );
  }

  Future<CarRuntimeResponse> _approveProposal(CarRuntimeCommand command) async {
    final selection = _proposalRoutes[command.payload['selectionId']];
    if (selection == null ||
        !_isCurrentLeader() ||
        selection.userId != currentUserId() ||
        sessionController.state.myMemberId != selection.memberId ||
        !sessionController.state.members.any(
          (member) =>
              member.id == selection.memberId &&
              member.userId == selection.userId,
        ) ||
        sessionController.state.ride?.id != selection.rideId ||
        (selection.operationId != null &&
            selection.operationId != command.operationId)) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    if (selection.operationId == null) {
      if (sessionController.state.activeRoute?.version !=
              selection.snapshot.routeVersion ||
          sessionController.state.ride?.activeRouteVersion !=
              selection.snapshot.routeVersion) {
        return _failure(command, 'selection_expired', retryable: false);
      }
      final stopError = _stopSnapshotError(
        selection.snapshot,
        hasProposedStops: selection.hasProposedStops,
      );
      if (stopError != null) {
        return _failure(command, stopError, retryable: false);
      }
      selection.operationId = command.operationId;
    }
    await sessionController.approveRouteProposal(
      selection.proposalId,
      originLat: selection.origin.latitude,
      originLng: selection.origin.longitude,
      candidate: selection.candidate,
    );
    _proposalRoutes.remove(command.payload['selectionId']);
    return CarRuntimeResponse.success(operationId: command.operationId);
  }

  Future<CarRuntimeResponse> _resolveProposal(CarRuntimeCommand command) async {
    if (!_isCurrentMember()) {
      return _failure(command, 'not_a_member', retryable: false);
    }
    await sessionController.resolveRouteProposal(
      command.payload['proposalId']! as String,
      command.payload['resolution']! as String,
    );
    return CarRuntimeResponse.success(operationId: command.operationId);
  }

  bool _isWaitingLeader() {
    final state = sessionController.state;
    return currentUserId() != null &&
        state.status == RideSessionStatus.waitingRoom &&
        state.members.any(
          (member) =>
              member.id == state.myMemberId &&
              member.isLeader &&
              member.userId == currentUserId(),
        );
  }

  Future<CarRuntimeResponse> _searchWaitingStopPlaces(
    CarRuntimeCommand command,
  ) async {
    if (!_isWaitingLeader()) {
      return _failure(command, 'leader_only', retryable: false);
    }
    final state = sessionController.state;
    final version = state.activeRoute?.version;
    if (version == null || state.ride == null) {
      return _failure(command, 'route_required', retryable: false);
    }
    final rideId = state.ride!.id;
    final userId = currentUserId()!;
    _clearSelections();
    final revision = _selectionRevision;
    final token = _newId();
    final suggestions = await rideApi.searchPlaces(
      command.payload['query']! as String,
      token,
    );
    if (revision != _selectionRevision ||
        !_isWaitingLeader() ||
        currentUserId() != userId ||
        sessionController.state.ride?.id != rideId ||
        sessionController.state.activeRoute?.version != version) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final suggestion in suggestions.take(_maximumResults)) {
      final id = _newId();
      _waitingPlaceSelections[id] = (
        rideId: rideId,
        userId: userId,
        routeVersion: version,
        placeId: suggestion.placeId,
        sessionToken: token,
      );
      items.add({'id': id, 'title': suggestion.description});
    }
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'items': items},
    );
  }

  Future<CarRuntimeResponse> _previewWaitingStop(
    CarRuntimeCommand command,
  ) async {
    final selection = _waitingPlaceSelections.remove(
      command.payload['selectionId'],
    );
    if (selection == null ||
        !_isWaitingLeader() ||
        selection.userId != currentUserId() ||
        selection.rideId != sessionController.state.ride?.id ||
        selection.routeVersion !=
            sessionController.state.activeRoute?.version) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final waypoints = List<RouteWaypoint>.of(
      sessionController.state.activeRoute?.waypoints ?? const [],
    );
    if (waypoints.length >= 8) {
      return _failure(command, 'route_waypoint_limit', retryable: false);
    }
    if (waypoints.any((stop) => stop.placeId == selection.placeId)) {
      return _failure(command, 'duplicate_stop', retryable: false);
    }
    final revision = _selectionRevision;
    final place = await rideApi.getPlaceDetails(
      selection.placeId,
      selection.sessionToken,
    );
    if (revision != _selectionRevision ||
        selection.routeVersion !=
            sessionController.state.activeRoute?.version ||
        selection.rideId != sessionController.state.ride?.id ||
        selection.userId != currentUserId() ||
        !_isWaitingLeader()) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    return _previewWaitingRoutes(command, [
      ...waypoints,
      RouteWaypoint(
        placeId: place.placeId,
        name: place.name,
        lat: place.lat,
        lng: place.lng,
      ),
    ], stopName: place.name);
  }

  Future<CarRuntimeResponse> _previewWaitingRouteEdit(
    CarRuntimeCommand command,
  ) async {
    if (!_isWaitingLeader()) {
      return _failure(command, 'leader_only', retryable: false);
    }
    if (command.payload['routeVersion'] !=
        sessionController.state.activeRoute?.version) {
      return _failure(command, 'route_version_mismatch', retryable: false);
    }
    final waypoints = List<RouteWaypoint>.of(
      sessionController.state.activeRoute?.waypoints ?? const [],
    );
    final index = command.payload['stopIndex']! as int;
    final action = command.payload['action']! as String;
    if (index >= waypoints.length ||
        (action == 'moveUp' && index == 0) ||
        (action == 'moveDown' && index == waypoints.length - 1)) {
      return _failure(command, 'invalid_payload', retryable: false);
    }
    final stop = waypoints.removeAt(index);
    if (action == 'plan') {
      waypoints.insert(
        index,
        RouteWaypoint(
          placeId: stop.placeId,
          name: stop.name,
          lat: stop.lat,
          lng: stop.lng,
          stopType: stop.stopType,
          category: RouteStopCategory.values.byName(
            command.payload['category']! as String,
          ),
          dwellS: command.payload['dwellS']! as int,
          notes: (command.payload['notes']! as String).trim(),
        ),
      );
    } else if (action != 'remove') {
      waypoints.insert(action == 'moveUp' ? index - 1 : index + 1, stop);
    }
    return _previewWaitingRoutes(command, waypoints);
  }

  Future<CarRuntimeResponse> _previewWaitingRoutes(
    CarRuntimeCommand command,
    List<RouteWaypoint> waypoints, {
    String? stopName,
  }) async {
    final state = sessionController.state;
    final version = state.activeRoute?.version;
    if (!_isWaitingLeader() || state.ride == null || version == null) {
      return _failure(command, 'action_not_available', retryable: false);
    }
    final rideId = state.ride!.id;
    final userId = currentUserId()!;
    _clearSelections();
    final revision = _selectionRevision;
    final candidates = await rideApi.getRouteOptions(
      rideId,
      waypoints: waypoints,
      expectedRouteVersion: version,
    );
    if (revision != _selectionRevision ||
        !_isWaitingLeader() ||
        currentUserId() != userId ||
        sessionController.state.ride?.id != rideId ||
        sessionController.state.activeRoute?.version != version) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final candidate in candidates.take(_maximumResults)) {
      final id = _newId();
      _waitingRouteSelections[id] = (
        rideId: rideId,
        userId: userId,
        routeVersion: version,
        waypoints: waypoints,
        candidate: candidate,
      );
      items.add({
        'id': id,
        'title':
            '${_durationLabel(candidate.durationS)} - ${_distanceLabel(candidate.distanceM)}',
        'durationS': candidate.durationS,
        'distanceM': candidate.distanceM,
        'encodedPolyline': candidate.encodedPolyline,
      });
    }
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {
        'items': items,
        'destinationName': state.ride!.destinationName,
        'waypointNames': waypoints.map((stop) => stop.name).toList(),
        'stopName': ?stopName,
      },
    );
  }

  Future<CarRuntimeResponse> _selectWaitingRoute(
    CarRuntimeCommand command,
  ) async {
    final id = command.payload['selectionId']! as String;
    final selection = _waitingRouteSelections[id];
    if (selection == null ||
        selection.userId != currentUserId() ||
        !_isWaitingLeader() ||
        sessionController.state.ride?.id != selection.rideId ||
        sessionController.state.activeRoute?.version !=
            selection.routeVersion) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    await sessionController.selectWaitingRoute(
      selection.candidate,
      expectedRouteVersion: selection.routeVersion,
      waypoints: selection.waypoints,
    );
    _waitingRouteSelections.remove(id);
    return CarRuntimeResponse.success(operationId: command.operationId);
  }

  Future<CarRuntimeResponse> _searchAlongRoutePlaces(
    CarRuntimeCommand command,
  ) async {
    if (!_isCurrentLeader()) {
      return _failure(command, 'leader_only', retryable: false);
    }
    final ride = sessionController.state.ride!;
    final routeVersion = ride.activeRouteVersion;
    final snapshot = _captureActiveRouteSnapshot();
    if (routeVersion == null || snapshot == null) {
      return _failure(command, 'route_required', retryable: false);
    }
    final userId = currentUserId();
    final revision = ++_selectionRevision;
    _activePlaceSelections.clear();
    _activeStopSelections.clear();
    _waitingRouteSelections.clear();
    _activeRouteSelections.clear();
    final readiness = await phoneSetupGate.readinessFor(
      CarPhoneSetupOperation.navigation,
    );
    if (!readiness.allowed) {
      return _failure(command, 'phone_setup_required', retryable: false);
    }
    final origin = await currentLocationProvider.getCurrentLocation();
    final places = await rideApi.searchPlacesAlongRoute(
      rideId: ride.id,
      expectedRouteVersion: routeVersion,
      input: command.payload['query']! as String,
      originLat: origin.latitude,
      originLng: origin.longitude,
    );
    if (revision != _selectionRevision ||
        currentUserId() != userId ||
        !_isCurrentLeader() ||
        sessionController.state.ride?.id != ride.id ||
        sessionController.state.ride?.activeRouteVersion != routeVersion) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final place in places.take(_maximumResults)) {
      final selectionId = _newId();
      _activeStopSelections[selectionId] = (place: place, snapshot: snapshot);
      items.add({'id': selectionId, 'title': place.name});
    }
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'items': items},
    );
  }

  Future<CarRuntimeResponse> _previewActiveRouteForStop(
    CarRuntimeCommand command,
  ) async {
    final selection = _activeStopSelections.remove(
      command.payload['selectionId'],
    );
    if (selection == null ||
        sessionController.state.ride?.id != selection.snapshot.rideId ||
        sessionController.state.ride?.activeRouteVersion !=
            selection.snapshot.routeVersion) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final stopError = _stopSnapshotError(
      selection.snapshot,
      hasProposedStops: true,
    );
    if (stopError != null) {
      return _failure(command, stopError, retryable: false);
    }
    final waypoints = selection.snapshot.remainingWaypoints;
    if (waypoints.length >= 8) {
      return _failure(command, 'route_waypoint_limit', retryable: false);
    }
    final place = selection.place;
    if (waypoints.any((waypoint) => waypoint.placeId == place.placeId)) {
      return _failure(command, 'duplicate_stop', retryable: false);
    }
    return _makeActiveRoutePreview(
      command,
      snapshot: selection.snapshot,
      waypoints: [
        ...waypoints,
        RouteWaypoint(
          placeId: place.placeId,
          name: place.name,
          lat: place.lat,
          lng: place.lng,
          stopType: RouteStopType.alongRouteStop,
        ),
      ],
      stopName: place.name,
    );
  }

  Future<CarRuntimeResponse> _previewActiveStopPlanEdit(
    CarRuntimeCommand command,
  ) async {
    if (!_isCurrentLeader()) {
      return _failure(command, 'leader_only', retryable: false);
    }
    final state = sessionController.state;
    final route = state.activeRoute;
    final progress = state.routeProgress;
    final routeVersion = command.payload['routeVersion']! as int;
    final stopIndex = command.payload['stopIndex']! as int;
    if (route == null || route.version != routeVersion) {
      return _failure(command, 'route_version_mismatch', retryable: false);
    }
    final snapshot = _captureActiveRouteSnapshot();
    if (snapshot == null) {
      return _failure(command, 'route_required', retryable: false);
    }
    final stopError = _stopSnapshotError(snapshot, hasProposedStops: true);
    if (stopError != null) {
      return _failure(command, stopError, retryable: false);
    }
    final nextStopIndex = progress!.nextStopIndex;
    if (stopIndex != nextStopIndex) {
      return _failure(command, 'stop_progress_changed', retryable: false);
    }
    if (stopIndex >= route.waypoints.length) {
      return _failure(command, 'invalid_payload', retryable: false);
    }
    final waypoints = List<RouteWaypoint>.of(
      route.waypoints.skip(nextStopIndex),
    );
    final relativeIndex = stopIndex - nextStopIndex;
    final action = command.payload['action']! as String;
    if (action == 'remove') {
      waypoints.removeAt(relativeIndex);
    } else {
      final stop = waypoints[relativeIndex];
      waypoints[relativeIndex] = RouteWaypoint(
        placeId: stop.placeId,
        name: stop.name,
        lat: stop.lat,
        lng: stop.lng,
        stopType: stop.stopType,
        category: RouteStopCategory.values.byName(
          command.payload['category']! as String,
        ),
        dwellS: command.payload['dwellS']! as int,
        notes: (command.payload['notes']! as String).trim(),
      );
    }
    return _makeActiveRoutePreview(
      command,
      snapshot: snapshot,
      waypoints: waypoints,
    );
  }

  Future<CarRuntimeResponse> _previewActiveRouteForDestination(
    CarRuntimeCommand command,
  ) async {
    final selectionId = command.payload['selectionId']! as String;
    final selection = _activePlaceSelections.remove(selectionId);
    if (selection == null) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    return _makeActiveRoutePreview(
      command,
      snapshot: selection.snapshot,
      destinationPlaceId: selection.place.placeId,
      destinationSessionToken: selection.place.sessionToken,
    );
  }

  Future<CarRuntimeResponse> _makeActiveRoutePreview(
    CarRuntimeCommand command, {
    String? destinationPlaceId,
    String? destinationSessionToken,
    List<RouteWaypoint>? waypoints,
    String? stopName,
    _ActiveRouteSnapshot? snapshot,
  }) async {
    if (!_isCurrentLeader()) {
      return _failure(command, 'leader_only', retryable: false);
    }
    final ride = sessionController.state.ride;
    final routeVersion = ride?.activeRouteVersion;
    if (ride == null || routeVersion == null) {
      return _failure(command, 'route_required', retryable: false);
    }
    snapshot ??= _captureActiveRouteSnapshot();
    if (snapshot == null ||
        snapshot.rideId != ride.id ||
        snapshot.routeVersion != routeVersion) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final previewWaypoints = waypoints ?? snapshot.remainingWaypoints;
    final stopError = _stopSnapshotError(
      snapshot,
      hasProposedStops: previewWaypoints.isNotEmpty,
    );
    if (stopError != null) {
      return _failure(command, stopError, retryable: false);
    }
    final userId = currentUserId();
    if (userId == null) {
      return _failure(command, 'auth_required', retryable: false);
    }
    final revision = ++_selectionRevision;
    _activeRouteSelections.clear();
    final readiness = await phoneSetupGate.readinessFor(
      CarPhoneSetupOperation.navigation,
    );
    if (!readiness.allowed) {
      return _failure(command, 'phone_setup_required', retryable: false);
    }
    final origin = await currentLocationProvider.getCurrentLocation();
    if (!_validCoordinates(origin.latitude, origin.longitude)) {
      return _failure(command, 'location_unavailable', retryable: true);
    }
    final preview = await rideApi.previewActiveRoute(
      rideId: ride.id,
      expectedRouteVersion: routeVersion,
      expectedStopIndex: snapshot.stopIndex,
      originLat: origin.latitude,
      originLng: origin.longitude,
      destinationPlaceId: destinationPlaceId,
      destinationSessionToken: destinationSessionToken,
      waypoints: previewWaypoints,
    );
    final currentStopError = _stopSnapshotError(
      snapshot,
      hasProposedStops: previewWaypoints.isNotEmpty,
    );
    if (currentStopError != null) {
      return _failure(command, currentStopError, retryable: false);
    }
    if (revision != _selectionRevision ||
        currentUserId() != userId ||
        !_isCurrentLeader() ||
        sessionController.state.ride?.id != ride.id ||
        sessionController.state.ride?.activeRouteVersion != routeVersion ||
        preview.baseRouteVersion != routeVersion) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    final items = <Map<String, Object?>>[];
    for (final candidate in preview.candidates.take(_maximumResults)) {
      final selectionId = _newId();
      _activeRouteSelections[selectionId] = _ActiveRouteSelection(
        rideId: ride.id,
        userId: userId,
        memberId: sessionController.state.myMemberId!,
        expectedRouteVersion: preview.baseRouteVersion,
        origin: preview.origin,
        destination: preview.destination,
        waypoints: preview.waypoints,
        candidate: candidate,
        snapshot: snapshot,
      );
      items.add({
        'id': selectionId,
        'title':
            '${_durationLabel(candidate.durationS)} - '
            '${_distanceLabel(candidate.distanceM)}',
      });
    }
    _activePlacesSessionToken = null;
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {
        'destinationName': preview.destination.name,
        'stopName': ?stopName,
        'items': items,
      },
    );
  }

  Future<CarRuntimeResponse> _replaceActiveRoute(
    CarRuntimeCommand command,
  ) async {
    final selectionId = command.payload['selectionId']! as String;
    final selection = _activeRouteSelections[selectionId];
    if (selection == null) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    if (sessionController.state.ride?.id != selection.rideId) {
      return _failure(command, 'ride_not_found', retryable: false);
    }
    if (!_isCurrentLeader() ||
        currentUserId() != selection.userId ||
        sessionController.state.myMemberId != selection.memberId ||
        !sessionController.state.members.any(
          (member) =>
              member.id == selection.memberId &&
              member.userId == selection.userId,
        )) {
      return _failure(command, 'leader_only', retryable: false);
    }
    if (selection.operationId != null &&
        selection.operationId != command.operationId) {
      return _failure(command, 'selection_expired', retryable: false);
    }
    if (selection.operationId == null) {
      if (sessionController.state.ride?.activeRouteVersion !=
          selection.expectedRouteVersion) {
        return _failure(command, 'selection_expired', retryable: false);
      }
      final stopError = _stopSnapshotError(
        selection.snapshot,
        hasProposedStops: selection.waypoints.isNotEmpty,
      );
      if (stopError != null) {
        return _failure(command, stopError, retryable: false);
      }
      selection.operationId = command.operationId;
    }
    await sessionController.replaceActiveRoute(
      expectedRouteVersion: selection.expectedRouteVersion,
      operationId: command.operationId,
      originLat: selection.origin.lat,
      originLng: selection.origin.lng,
      destination: selection.destination,
      waypoints: selection.waypoints,
      candidate: selection.candidate,
    );
    _activeRouteSelections.remove(selectionId);
    return CarRuntimeResponse.success(
      operationId: command.operationId,
      data: {'routeVersion': sessionController.state.activeRoute?.version},
    );
  }

  bool get _canPrepareNewRide =>
      sessionController.state.status == RideSessionStatus.idle ||
      sessionController.state.status == RideSessionStatus.ended;

  String _displayNameFor(CarRuntimeCommand command) {
    final entered = command.payload['displayName'] as String?;
    final name = validCarProfileDisplayName(
      entered ?? currentProfileDisplayName?.call(),
    );
    if (name == null) {
      throw const ApiFailure(
        'Complete setup on phone.',
        code: 'phone_setup_required',
      );
    }
    return name;
  }

  bool _isCurrentLeader() {
    final state = sessionController.state;
    return state.status == RideSessionStatus.activeRide &&
        state.members.any(
          (member) => member.id == state.myMemberId && member.isLeader,
        );
  }

  _ActiveRouteSnapshot? _captureActiveRouteSnapshot() {
    final state = sessionController.state;
    final ride = state.ride;
    final route = state.activeRoute;
    if (ride == null ||
        route == null ||
        ride.activeRouteVersion != route.version) {
      return null;
    }
    final progress = state.routeProgress;
    return _ActiveRouteSnapshot(
      rideId: ride.id,
      routeVersion: route.version,
      stopIndex: progress?.routeVersion == route.version
          ? progress?.nextStopIndex
          : null,
      waypoints: List.of(route.waypoints),
    );
  }

  String? _stopSnapshotError(
    _ActiveRouteSnapshot snapshot, {
    required bool hasProposedStops,
  }) {
    final progress = sessionController.state.routeProgress;
    if (progress?.status == RideRouteProgressStatus.waiting) {
      return 'stop_waiting';
    }
    if ((snapshot.stopIndex == null &&
            (snapshot.waypoints.isNotEmpty || hasProposedStops)) ||
        progress?.routeVersion !=
            (snapshot.stopIndex == null ? null : snapshot.routeVersion) ||
        progress?.nextStopIndex != snapshot.stopIndex) {
      return 'stop_progress_changed';
    }
    return null;
  }

  @override
  void handleAuthStateChanged() {
    _clearSelections();
    _placesSessionToken = null;
    _activePlacesSessionToken = null;
    _selectedOrigin = null;
    unawaited(recentDestinationStore.clear());
  }

  void _clearSelections() {
    _selectionRevision++;
    _proposalPlaces.clear();
    _proposalRoutes.clear();
    _waitingRouteSelections.clear();
    _waitingPlaceSelections.clear();
    _placeSelections.clear();
    _routeSelections.clear();
    _activePlaceSelections.clear();
    _activeRouteSelections.clear();
    _activeStopSelections.clear();
  }

  bool _validCoordinates(double latitude, double longitude) =>
      latitude.isFinite &&
      longitude.isFinite &&
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;

  String _durationLabel(int seconds) => '${(seconds / 60).round()} min';

  String _distanceLabel(int meters) =>
      meters >= 1000 ? '${(meters / 1000).toStringAsFixed(1)} km' : '$meters m';

  String _newId() => List<int>.generate(
    16,
    (_) => _random.nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();

  CarRuntimeResponse _failure(
    CarRuntimeCommand command,
    String errorCode, {
    required bool retryable,
  }) => CarRuntimeResponse.failure(
    operationId: command.operationId,
    errorCode: errorCode,
    retryable: retryable,
  );
}

String? validCarProfileDisplayName(String? value) {
  if (value == null || RegExp(r'[\x00-\x1F\x7F-\x9F]').hasMatch(value)) {
    return null;
  }
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed.length > 32) {
    return null;
  }
  return trimmed;
}

final class _PlaceSelection {
  const _PlaceSelection({required this.placeId, required this.sessionToken});

  final String placeId;
  final String sessionToken;
}

final class _RouteSelection {
  const _RouteSelection({
    required this.destinationPlaceId,
    required this.destinationName,
    required this.destinationLatitude,
    required this.destinationLongitude,
    required this.originPlaceId,
    required this.originName,
    required this.originLatitude,
    required this.originLongitude,
    required this.candidate,
  });

  final String destinationPlaceId;
  final String destinationName;
  final double destinationLatitude;
  final double destinationLongitude;
  final String originPlaceId;
  final String originName;
  final double originLatitude;
  final double originLongitude;
  final RouteCandidate candidate;
}

final class _SelectedOrigin {
  const _SelectedOrigin({
    required this.placeId,
    required this.name,
    required this.latitude,
    required this.longitude,
  });

  final String placeId;
  final String name;
  final double latitude;
  final double longitude;
}

final class _ActiveRouteSelection {
  _ActiveRouteSelection({
    required this.rideId,
    required this.userId,
    required this.memberId,
    required this.expectedRouteVersion,
    required this.origin,
    required this.destination,
    required this.waypoints,
    required this.candidate,
    required this.snapshot,
  });

  final String rideId;
  final String userId;
  final String memberId;
  String? operationId;
  final int expectedRouteVersion;
  final PlaceDetails origin;
  final PlaceDetails destination;
  final List<RouteWaypoint> waypoints;
  final RouteCandidate candidate;
  final _ActiveRouteSnapshot snapshot;
}

final class _ActiveRouteSnapshot {
  const _ActiveRouteSnapshot({
    required this.rideId,
    required this.routeVersion,
    required this.stopIndex,
    required this.waypoints,
  });

  final String rideId;
  final int routeVersion;
  final int? stopIndex;
  final List<RouteWaypoint> waypoints;

  List<RouteWaypoint> get remainingWaypoints =>
      stopIndex == null ? const [] : waypoints.skip(stopIndex!).toList();
}

final class _ProposalRouteSelection {
  _ProposalRouteSelection({
    required this.rideId,
    required this.userId,
    required this.memberId,
    required this.proposalId,
    required this.origin,
    required this.candidate,
    required this.snapshot,
    required this.hasProposedStops,
  });

  final String rideId;
  final String userId;
  final String memberId;
  final String proposalId;
  final DeviceLocation origin;
  final RouteCandidate candidate;
  final _ActiveRouteSnapshot snapshot;
  final bool hasProposedStops;
  String? operationId;
}
