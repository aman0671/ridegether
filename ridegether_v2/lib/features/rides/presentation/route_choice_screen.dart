import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';

import '../../navigation/application/route_geometry.dart';
import '../application/ride_session_controller.dart';
import '../../../core/api/api_failure.dart';
import '../../../core/theme/ride_gether_colors.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../../../core/widgets/brand_gradient_button.dart';
import '../data/ride_api.dart';
import '../domain/route_candidate.dart';

/// The only file in Stage 1 that imports google_navigation_flutter directly,
/// per the RideGether-owned-abstraction rule; this is a plain map preview
/// (not guidance), so it stays local to the route-choice UI.
class RouteChoiceScreen extends StatefulWidget {
  const RouteChoiceScreen({
    super.key,
    required this.rideApi,
    required this.sessionController,
    this.routeMapBuilder,
  });

  final RideApi rideApi;
  final RideSessionController sessionController;
  final Widget Function(
    List<RouteCandidate> candidates,
    int selectedIndex,
    ValueChanged<int> onSelected,
  )?
  routeMapBuilder;

  @override
  State<RouteChoiceScreen> createState() => _RouteChoiceScreenState();
}

class _RouteChoiceScreenState extends State<RouteChoiceScreen> {
  late Future<List<RouteCandidate>> _candidatesFuture;
  late String _selectedTravelMode;
  bool _modeChangePending = false;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _selectedTravelMode = widget.sessionController.state.ride!.travelMode;
    final rideId = widget.sessionController.state.ride!.id;
    _candidatesFuture = widget.rideApi.getRouteOptions(rideId);
  }

  Future<List<RouteCandidate>> _persistModeAndLoad(String travelMode) async {
    final previousTravelMode =
        widget.sessionController.state.ride?.travelMode ?? 'TWO_WHEELER';
    try {
      await widget.sessionController.setTravelMode(travelMode);
      final state = widget.sessionController.state;
      if (state.status == RideSessionStatus.error) {
        if (mounted && _selectedTravelMode == travelMode) {
          _selectedTravelMode = previousTravelMode;
        }
        throw ApiFailure(
          state.errorMessage ?? 'Could not change the route mode.',
        );
      }
      return await widget.rideApi.getRouteOptions(state.ride!.id);
    } finally {
      if (mounted) setState(() => _modeChangePending = false);
    }
  }

  void _changeTravelMode(String travelMode) {
    if (_modeChangePending || travelMode == _selectedTravelMode) return;
    setState(() {
      _modeChangePending = true;
      _selectedTravelMode = travelMode;
      _selectedIndex = 0;
      _candidatesFuture = _persistModeAndLoad(travelMode);
    });
  }

  Future<void> _confirm(RouteCandidate candidate) async {
    await widget.sessionController.selectRoute(candidate);
    if (!mounted) return;
    final ride = widget.sessionController.state.ride;
    if (ride != null &&
        widget.sessionController.state.status != RideSessionStatus.error) {
      context.go('/ride/${ride.id}/waiting');
    }
  }

  @override
  Widget build(BuildContext context) {
    final ride = widget.sessionController.state.ride;
    final canReturnToWaiting =
        ride?.isWaiting == true &&
        widget.sessionController.state.activeRoute != null;
    return Scaffold(
      appBar: AppBar(
        leading: canReturnToWaiting
            ? IconButton(
                key: const Key('returnToWaitingRoomButton'),
                onPressed: () => context.go('/ride/${ride!.id}/waiting'),
                tooltip: 'Return to Waiting Room',
                icon: const Icon(Icons.arrow_back_rounded),
              )
            : null,
        title: const Text('Choose a route'),
      ),
      body: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ChoiceChip(
                    key: const Key('routeModeMotorcycle'),
                    avatar: Icon(
                      Icons.two_wheeler,
                      color: _selectedTravelMode == 'TWO_WHEELER'
                          ? RideGetherColors.accentSolid
                          : RideGetherColors.textSecondary,
                    ),
                    label: const Text('Motorcycle'),
                    selected: _selectedTravelMode == 'TWO_WHEELER',
                    onSelected: _modeChangePending
                        ? null
                        : (_) => _changeTravelMode('TWO_WHEELER'),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    key: const Key('routeModeCar'),
                    avatar: Icon(
                      Icons.directions_car,
                      color: _selectedTravelMode == 'DRIVE'
                          ? RideGetherColors.accentSolid
                          : RideGetherColors.textSecondary,
                    ),
                    label: const Text('Car'),
                    selected: _selectedTravelMode == 'DRIVE',
                    onSelected: _modeChangePending
                        ? null
                        : (_) => _changeTravelMode('DRIVE'),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<RouteCandidate>>(
              future: _candidatesFuture,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  final error = snapshot.error;
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          error is ApiFailure
                              ? error.message
                              : 'Could not load routes. Please try again.',
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _candidatesFuture = widget.rideApi.getRouteOptions(
                              widget.sessionController.state.ride!.id,
                            );
                          }),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  );
                }
                final candidates = snapshot.data;
                if (candidates == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (candidates.isEmpty) {
                  return const Center(child: Text('No routes found.'));
                }
                final selected =
                    candidates[_selectedIndex.clamp(0, candidates.length - 1)];
                return Column(
                  children: [
                    Expanded(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child:
                                widget.routeMapBuilder?.call(
                                  candidates,
                                  _selectedIndex,
                                  _selectRouteIndex,
                                ) ??
                                _CandidateRouteMap(
                                  candidates: candidates,
                                  selectedIndex: _selectedIndex,
                                  onSelected: _selectRouteIndex,
                                ),
                          ),
                          const Positioned(
                            left: 12,
                            top: 12,
                            child: Card(
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                child: Text(
                                  'Tap a route on the map to select it',
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 92,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        itemCount: candidates.length,
                        itemBuilder: (context, index) {
                          final candidate = candidates[index];
                          final isSelected = index == _selectedIndex;
                          return SizedBox(
                            width: 160,
                            child: Card(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  RideGetherRadii.card,
                                ),
                                side: BorderSide(
                                  color: isSelected
                                      ? RideGetherColors.borderFocus
                                      : RideGetherColors.borderSubtle,
                                  width: isSelected ? 1.6 : 1,
                                ),
                              ),
                              child: InkWell(
                                onTap: () =>
                                    setState(() => _selectedIndex = index),
                                borderRadius: BorderRadius.circular(12),
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        'Route ${index + 1}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      Text(
                                        '${(candidate.durationS / 60).round()} min  •  '
                                        '${(candidate.distanceM / 1000).toStringAsFixed(1)} km',
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: ListenableBuilder(
                        listenable: widget.sessionController,
                        builder: (context, _) => Column(
                          children: [
                            if (widget.sessionController.state.errorMessage !=
                                null)
                              Text(
                                widget.sessionController.state.errorMessage!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            BrandGradientButton(
                              label: 'Use this route',
                              onPressed:
                                  widget.sessionController.state.status ==
                                      RideSessionStatus.loading
                                  ? null
                                  : () => _confirm(selected),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _selectRouteIndex(int index) {
    if (index != _selectedIndex) {
      setState(() => _selectedIndex = index);
    }
  }
}

class _CandidateRouteMap extends StatefulWidget {
  const _CandidateRouteMap({
    required this.candidates,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<RouteCandidate> candidates;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  State<_CandidateRouteMap> createState() => _CandidateRouteMapState();
}

class _CandidateRouteMapState extends State<_CandidateRouteMap> {
  GoogleMapViewController? _controller;
  List<Polyline> _polylines = const [];
  Map<String, int> _routeIndexByPolylineId = const {};
  Future<void> _mapOperation = Future<void>.value();
  int _routePointCount = 0;
  String? _mapError;

  @override
  void didUpdateWidget(covariant _CandidateRouteMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final routesChanged =
        oldWidget.candidates.map((route) => route.routeToken).join('|') !=
        widget.candidates.map((route) => route.routeToken).join('|');
    if (routesChanged) {
      _enqueueMapOperation(_drawRoutes);
    } else if (oldWidget.selectedIndex != widget.selectedIndex) {
      _enqueueMapOperation(_updateRouteStyles);
    }
  }

  Future<void> _enqueueMapOperation(Future<void> Function() operation) {
    _mapOperation = _mapOperation.then((_) async {
      if (!mounted || _controller == null) return;
      try {
        await operation();
        if (mounted && _mapError != null) setState(() => _mapError = null);
      } catch (error) {
        if (mounted) {
          setState(() {
            _mapError = 'Route map error: ${error.runtimeType}: $error';
          });
        }
      }
    });
    return _mapOperation;
  }

  List<LatLng> _routePoints(RouteCandidate candidate) =>
      decodeEncodedPolyline(candidate.encodedPolyline)
          .map(
            (point) =>
                LatLng(latitude: point.latitude, longitude: point.longitude),
          )
          .toList(growable: false);

  PolylineOptions _polylineOptions(List<LatLng> points, bool isSelected) =>
      PolylineOptions(
        points: points,
        clickable: true,
        visible: true,
        strokeColor: isSelected
            ? const Color(0xFF0B57D0)
            : const Color(0xFF5F6368),
        strokeWidth: isSelected ? 12 : 7,
        strokeJointType: StrokeJointType.round,
        zIndex: isSelected ? 10 : 1,
      );

  Future<void> _drawRoutes() async {
    final controller = _controller;
    if (controller == null) return;

    final decodedRoutes = widget.candidates.map(_routePoints).toList();
    final allPoints = decodedRoutes.expand((points) => points).toList();
    if (allPoints.isEmpty) {
      throw StateError('The route response contained no map geometry.');
    }

    // Add the selected route last as well as assigning it the highest z-index.
    // This keeps it above alternatives on renderers that draw equal overlays in
    // insertion order.
    final selectedIndex = widget.selectedIndex.clamp(
      0,
      decodedRoutes.length - 1,
    );
    final routeIndexes = <int>[
      for (var index = 0; index < decodedRoutes.length; index++)
        if (index != selectedIndex) index,
      selectedIndex,
    ];

    await controller.clearPolylines();
    await controller.clearMarkers();
    final added = await controller.addPolylines([
      for (final index in routeIndexes)
        _polylineOptions(decodedRoutes[index], index == selectedIndex),
    ]);
    if (added.length != routeIndexes.length ||
        added.any((line) => line == null)) {
      throw StateError(
        'The native map created ${added.whereType<Polyline>().length} of '
        '${routeIndexes.length} route lines.',
      );
    }
    _polylines = added.whereType<Polyline>().toList(growable: false);
    _routeIndexByPolylineId = {
      for (var index = 0; index < _polylines.length; index++)
        _polylines[index].polylineId: routeIndexes[index],
    };

    final selectedPoints = decodedRoutes[selectedIndex];
    await controller.addMarkers([
      MarkerOptions(
        position: selectedPoints.first,
        infoWindow: const InfoWindow(title: 'Origin'),
      ),
      MarkerOptions(
        position: selectedPoints.last,
        infoWindow: const InfoWindow(title: 'Destination'),
      ),
    ]);
    await controller.moveCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds.createBoundsFromPoints(allPoints),
        padding: 48,
      ),
    );
    if (mounted) {
      setState(() => _routePointCount = allPoints.length);
    }
  }

  Future<void> _updateRouteStyles() async {
    final controller = _controller;
    if (controller == null || _polylines.isEmpty) return;

    final updated = <Polyline>[];
    for (final polyline in _polylines) {
      final routeIndex = _routeIndexByPolylineId[polyline.polylineId];
      if (routeIndex == null) continue;
      final selected = routeIndex == widget.selectedIndex;
      updated.add(
        polyline.copyWith(
          options: polyline.options.copyWith(
            strokeColor: selected
                ? const Color(0xFF0B57D0)
                : const Color(0xFF5F6368),
            strokeWidth: selected ? 12 : 7,
            zIndex: selected ? 10 : 1,
            visible: true,
          ),
        ),
      );
    }
    final result = await controller.updatePolylines(updated);
    if (result.any((line) => line == null)) {
      throw StateError('The native map could not update every route line.');
    }
    _polylines = result.whereType<Polyline>().toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final selectedPoints = _routePoints(
      widget.candidates[widget.selectedIndex.clamp(
        0,
        widget.candidates.length - 1,
      )],
    );
    final initialTarget = selectedPoints.isEmpty
        ? const LatLng(latitude: 0, longitude: 0)
        : selectedPoints[selectedPoints.length ~/ 2];
    return Stack(
      children: [
        Positioned.fill(
          child: GoogleMapsMapView(
            initialCameraPosition: CameraPosition(
              target: initialTarget,
              zoom: 10,
            ),
            onPolylineClicked: (polylineId) {
              final routeIndex = _routeIndexByPolylineId[polylineId];
              if (routeIndex != null) widget.onSelected(routeIndex);
            },
            onViewCreated: (controller) async {
              _controller = controller;
              await _enqueueMapOperation(_drawRoutes);
            },
          ),
        ),
        if (_routePointCount > 0 && _mapError == null)
          Positioned(
            right: 12,
            top: 12,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Text(
                  widget.candidates.length == 1
                      ? '1 route available'
                      : '${widget.candidates.length} routes available',
                ),
              ),
            ),
          ),
        if (_mapError != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Card(
              color: Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: SelectableText(_mapError!),
              ),
            ),
          ),
      ],
    );
  }
}
