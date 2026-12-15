import 'dart:math';

import 'package:flutter/material.dart';

import '../../../core/api/api_failure.dart';
import '../../android_auto/application/car_phone_setup_gate.dart';
import '../../navigation/application/current_location_provider.dart';
import '../application/ride_session_controller.dart';
import '../data/ride_api.dart';
import '../domain/canonical_route.dart';
import '../domain/ride.dart';
import '../domain/ride_route_progress.dart';
import '../domain/route_candidate.dart';
import 'route_waypoint_picker_sheet.dart';

class ActiveRouteChangeSheet extends StatefulWidget {
  const ActiveRouteChangeSheet({
    super.key,
    required this.rideApi,
    required this.sessionController,
    this.phoneSetupGate,
    this.currentLocationProvider,
  });

  final RideApi rideApi;
  final RideSessionController sessionController;
  final CarPhoneSetupReadinessGate? phoneSetupGate;
  final CurrentLocationProvider? currentLocationProvider;

  @override
  State<ActiveRouteChangeSheet> createState() => _ActiveRouteChangeSheetState();
}

class _ActiveRouteChangeSheetState extends State<ActiveRouteChangeSheet> {
  final _queryController = TextEditingController();
  final _random = Random.secure();
  List<PlaceSuggestion> _suggestions = const [];
  List<RouteCandidate> _candidates = const [];
  late List<RouteWaypoint> _waypoints;
  String? _editingRideId;
  String? _editingMemberId;
  String? _editingUserId;
  int? _editingRouteVersion;
  int? _editingStopIndex;
  bool _baseHasStops = false;
  bool _hasBaseRoute = false;
  String? _placesSessionToken;
  final Map<RouteCandidate, String> _replacementOperationIds = Map.identity();
  String? _destinationName;
  String? _selectedDestinationPlaceId;
  PlaceDetails? _previewDestination;
  DeviceLocation? _previewOrigin;
  List<RouteWaypoint> _previewWaypoints = const [];
  int? _baseRouteVersion;
  bool _busy = false;
  String? _error;

  Ride? get _ride => widget.sessionController.state.ride;

  @override
  void initState() {
    super.initState();
    final state = widget.sessionController.state;
    final route = state.activeRoute;
    _editingRideId = state.ride?.id;
    _editingMemberId = state.myMemberId;
    for (final member in state.members) {
      if (member.id == _editingMemberId && member.isLeader) {
        _editingUserId = member.userId;
        break;
      }
    }
    _editingRouteVersion = _ride?.activeRouteVersion;
    _hasBaseRoute = route != null && route.version == _editingRouteVersion;
    _baseHasStops = route?.waypoints.isNotEmpty ?? false;
    final progress = state.routeProgress;
    _editingStopIndex = progress?.routeVersion == _editingRouteVersion
        ? progress?.nextStopIndex
        : null;
    _waypoints = _editingStopIndex == null && _baseHasStops
        ? []
        : List.of(
            (route?.waypoints ?? const <RouteWaypoint>[]).skip(
              _editingStopIndex ?? 0,
            ),
          );
  }

  String? _stopSnapshotError() {
    final progress = widget.sessionController.state.routeProgress;
    if (progress?.status == RideRouteProgressStatus.waiting) {
      return 'stop_waiting';
    }
    if (!_hasBaseRoute ||
        (_editingStopIndex == null &&
            (_baseHasStops || _waypoints.isNotEmpty)) ||
        progress?.routeVersion !=
            (_editingStopIndex == null ? null : _editingRouteVersion) ||
        progress?.nextStopIndex != _editingStopIndex) {
      return 'stop_progress_changed';
    }
    return null;
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_busy) return;
    final query = _queryController.text.trim();
    if (query.isEmpty || query.length > 100) {
      setState(
        () => _error = 'Enter a destination search up to 100 characters.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _suggestions = const [];
      _candidates = const [];
      _replacementOperationIds.clear();
    });
    try {
      final suggestions = await widget.rideApi.searchPlaces(
        query,
        _placesSessionToken ??= _newOpaqueValue(),
      );
      if (mounted) setState(() => _suggestions = suggestions.take(5).toList());
      if (suggestions.isEmpty && mounted) {
        setState(() => _error = 'No destinations found. Try another search.');
      }
    } on ApiFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Object {
      if (mounted) {
        setState(() => _error = 'Could not search destinations. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview({
    PlaceSuggestion? selection,
    bool preserveSelectedDestination = false,
  }) async {
    if (_busy) return;
    final ride = _ride;
    if (ride == null) return;
    final routeVersion = ride.activeRouteVersion;
    if (routeVersion != _editingRouteVersion) {
      setState(
        () => _error = 'The group route changed. Reopen the route editor.',
      );
      return;
    }
    if (routeVersion == null) {
      setState(() => _error = 'Refresh the ride before changing its route.');
      return;
    }
    final stopError = _stopSnapshotError();
    if (stopError != null) {
      setState(() => _error = ApiFailure.fromBackendCode(stopError).message);
      return;
    }
    final destinationPlaceId =
        selection?.placeId ??
        (preserveSelectedDestination ? _selectedDestinationPlaceId : null);
    final destinationSessionToken = destinationPlaceId == null
        ? null
        : selection == null
        ? _newOpaqueValue()
        : _placesSessionToken;
    setState(() {
      _busy = true;
      _error = null;
      _candidates = const [];
      _replacementOperationIds.clear();
    });
    try {
      final readiness =
          await (widget.phoneSetupGate ?? CarPhoneSetupGate.permissionHandler())
              .readinessFor(CarPhoneSetupOperation.navigation);
      if (!readiness.allowed) {
        throw const CurrentLocationException('Complete setup on phone.');
      }
      final location =
          await (widget.currentLocationProvider ??
                  const CarCurrentLocationProvider())
              .getCurrentLocation();
      final preview = await widget.rideApi.previewActiveRoute(
        rideId: ride.id,
        expectedRouteVersion: routeVersion,
        expectedStopIndex: _editingStopIndex,
        originLat: location.latitude,
        originLng: location.longitude,
        destinationPlaceId: destinationPlaceId,
        destinationSessionToken: destinationSessionToken,
        waypoints: _waypoints,
      );
      if (!mounted) return;
      final currentStopError = _stopSnapshotError();
      if (currentStopError != null) {
        setState(
          () => _error = ApiFailure.fromBackendCode(currentStopError).message,
        );
        return;
      }
      setState(() {
        _baseRouteVersion = preview.baseRouteVersion;
        _destinationName = preview.destination.name;
        _selectedDestinationPlaceId = destinationPlaceId;
        _previewDestination = preview.destination;
        _previewOrigin = location;
        _previewWaypoints = preview.waypoints;
        _candidates = preview.candidates.take(5).toList(growable: false);
        _placesSessionToken = null;
        _suggestions = const [];
      });
      if (preview.candidates.isEmpty) {
        setState(() => _error = 'No routes found for this destination.');
      }
    } on ApiFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on CurrentLocationException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object {
      if (mounted) {
        setState(
          () => _error = 'Could not preview the route. Refresh and retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addWaypoint() async {
    if (_waypoints.length >= 8) return;
    final ride = _ride;
    if (ride == null ||
        _editingRouteVersion == null ||
        ride.activeRouteVersion != _editingRouteVersion) {
      setState(
        () => _error = 'The group route changed. Reopen the route editor.',
      );
      return;
    }
    final waypoint = await showModalBottomSheet<RouteWaypoint>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => RouteWaypointPickerSheet(
        rideApi: widget.rideApi,
        rideId: ride.id,
        routeVersion: _editingRouteVersion,
        currentLocationProvider: widget.currentLocationProvider,
        phoneSetupGate: widget.phoneSetupGate,
      ),
    );
    if (!mounted || waypoint == null) return;
    if (_waypoints.any((existing) => existing.placeId == waypoint.placeId)) {
      setState(() => _error = 'That stop is already in the itinerary.');
      return;
    }
    _updateWaypoints([..._waypoints, waypoint]);
  }

  void _updateWaypoints(List<RouteWaypoint> waypoints) {
    setState(() {
      _waypoints = waypoints;
      _error = null;
    });
    _preview(preserveSelectedDestination: true);
  }

  Future<void> _editWaypoint(int index) async {
    final stop = _waypoints[index];
    final edited = await showModalBottomSheet<RouteWaypoint>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => RouteWaypointPickerSheet(
        rideApi: widget.rideApi,
        initialWaypoint: stop,
      ),
    );
    if (!mounted ||
        edited == null ||
        _waypoints.length <= index ||
        _waypoints[index] != stop) {
      return;
    }
    _updateWaypoints(List.of(_waypoints)..[index] = edited);
  }

  void _moveWaypoint(int oldIndex, int newIndex) {
    final next = List<RouteWaypoint>.of(_waypoints);
    final waypoint = next.removeAt(oldIndex);
    next.insert(newIndex, waypoint);
    _updateWaypoints(next);
  }

  void _removeWaypoint(int index) {
    final next = List<RouteWaypoint>.of(_waypoints)..removeAt(index);
    _updateWaypoints(next);
  }

  Future<void> _apply(RouteCandidate candidate) async {
    final ride = _ride;
    final routeVersion = _baseRouteVersion;
    final destinationName = _destinationName;
    final destination = _previewDestination;
    final origin = _previewOrigin;
    if (ride == null ||
        routeVersion == null ||
        destinationName == null ||
        destination == null ||
        origin == null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Change route for everyone?'),
        content: Text('Use the new route to $destinationName for all riders?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Use this route'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;

    final state = widget.sessionController.state;
    final currentRide = state.ride;
    final leaders = state.members.where(
      (member) => member.id == state.myMemberId && member.isLeader,
    );
    if (state.status != RideSessionStatus.activeRide ||
        currentRide?.id != _editingRideId ||
        state.myMemberId != _editingMemberId ||
        leaders.isEmpty ||
        leaders.first.userId != _editingUserId) {
      setState(() => _error = 'The ride or your membership changed.');
      return;
    }
    final isRetry = _replacementOperationIds.containsKey(candidate);
    if (!isRetry) {
      if (currentRide!.activeRouteVersion != routeVersion) {
        setState(
          () => _error = 'The group route changed. Reopen the route editor.',
        );
        return;
      }
      final stopError = _stopSnapshotError();
      if (stopError != null) {
        setState(() => _error = ApiFailure.fromBackendCode(stopError).message);
        return;
      }
    }

    setState(() {
      _busy = true;
      _error = null;
      _replacementOperationIds.putIfAbsent(candidate, _newUuid);
    });
    try {
      await widget.sessionController.replaceActiveRoute(
        expectedRouteVersion: routeVersion,
        operationId: _replacementOperationIds[candidate]!,
        originLat: origin.latitude,
        originLng: origin.longitude,
        destination: destination,
        waypoints: _previewWaypoints,
        candidate: candidate,
      );
      if (mounted) Navigator.of(context).pop();
    } on ApiFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on CurrentLocationException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object {
      if (mounted) {
        setState(() => _error = 'Could not update the group route. Retry.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _newOpaqueValue() => List<int>.generate(
    16,
    (_) => _random.nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();

  String _newUuid() {
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.viewInsetsOf(context).bottom + 16,
      ),
      child: ListView(
        shrinkWrap: true,
        children: [
          Text(
            'Change group route',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text('Stops (${_waypoints.length}/8)')),
              IconButton(
                tooltip: 'Add stop',
                onPressed: _busy || _waypoints.length >= 8
                    ? null
                    : _addWaypoint,
                icon: const Icon(Icons.add_location_alt_outlined),
              ),
            ],
          ),
          if (_waypoints.isNotEmpty)
            SizedBox(
              height: (_waypoints.length * 44).clamp(44, 132).toDouble(),
              child: ListView.builder(
                itemCount: _waypoints.length,
                itemExtent: 44,
                itemBuilder: (context, index) {
                  final waypoint = _waypoints[index];
                  return Row(
                    key: ValueKey(waypoint.placeId),
                    children: [
                      Expanded(
                        child: Text(
                          '${index + 1}. ${waypoint.name}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Edit stop plan',
                        onPressed: _busy ? null : () => _editWaypoint(index),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: 'Move stop up',
                        onPressed: _busy || index == 0
                            ? null
                            : () => _moveWaypoint(index, index - 1),
                        icon: const Icon(Icons.arrow_upward_rounded),
                      ),
                      IconButton(
                        tooltip: 'Move stop down',
                        onPressed: _busy || index == _waypoints.length - 1
                            ? null
                            : () => _moveWaypoint(index, index + 1),
                        icon: const Icon(Icons.arrow_downward_rounded),
                      ),
                      IconButton(
                        tooltip: 'Remove stop',
                        onPressed: _busy ? null : () => _removeWaypoint(index),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  );
                },
              ),
            ),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _preview(),
            icon: const Icon(Icons.alt_route_rounded),
            label: const Text('Find alternatives to current destination'),
          ),
          TextField(
            controller: _queryController,
            maxLength: 100,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              labelText: 'New destination',
              suffixIcon: IconButton(
                tooltip: 'Search destinations',
                onPressed: _busy ? null : _search,
                icon: const Icon(Icons.search_rounded),
              ),
            ),
          ),
          for (final suggestion in _suggestions.take(5))
            ListTile(
              title: Text(suggestion.description),
              onTap: _busy ? null : () => _preview(selection: suggestion),
            ),
          if (_busy) const Center(child: CircularProgressIndicator()),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          for (final candidate in _candidates)
            ListTile(
              title: Text(
                '${(candidate.durationS / 60).round()} min - '
                '${(candidate.distanceM / 1000).toStringAsFixed(1)} km',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _busy ? null : () => _apply(candidate),
            ),
        ],
      ),
    ),
  );
}
