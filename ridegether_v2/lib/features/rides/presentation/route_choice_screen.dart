import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';

import '../application/ride_session_controller.dart';
import '../data/ride_api.dart';
import '../domain/route_candidate.dart';

/// The only file in Stage 1 that imports google_navigation_flutter directly,
/// per the RideGether-owned-abstraction rule; this is a plain map preview
/// (not guidance), so it stays local to the route-choice UI.
class RouteChoiceScreen extends StatefulWidget {
  const RouteChoiceScreen({super.key, required this.rideApi, required this.sessionController});

  final RideApi rideApi;
  final RideSessionController sessionController;

  @override
  State<RouteChoiceScreen> createState() => _RouteChoiceScreenState();
}

class _RouteChoiceScreenState extends State<RouteChoiceScreen> {
  late final Future<List<RouteCandidate>> _candidatesFuture;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    final rideId = widget.sessionController.state.ride!.id;
    _candidatesFuture = widget.rideApi.getRouteOptions(rideId);
  }

  Future<void> _confirm(RouteCandidate candidate) async {
    await widget.sessionController.selectRoute(candidate);
    if (!mounted) return;
    final ride = widget.sessionController.state.ride;
    if (ride != null) {
      context.go('/ride/${ride.id}/waiting');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Choose a route')),
      body: FutureBuilder<List<RouteCandidate>>(
        future: _candidatesFuture,
        builder: (context, snapshot) {
          final candidates = snapshot.data;
          if (candidates == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (candidates.isEmpty) {
            return const Center(child: Text('No routes found.'));
          }
          final selected = candidates[_selectedIndex.clamp(0, candidates.length - 1)];
          return Column(
            children: [
              SizedBox(height: 220, child: _CandidateRouteMap(candidate: selected)),
              Expanded(
                child: ListView.builder(
                  itemCount: candidates.length,
                  itemBuilder: (context, index) {
                    final candidate = candidates[index];
                    return Card(
                      child: ListTile(
                        selected: index == _selectedIndex,
                        title: Text('${(candidate.distanceM / 1000).toStringAsFixed(1)} km'),
                        subtitle: Text('${(candidate.durationS / 60).round()} min'),
                        onTap: () => setState(() => _selectedIndex = index),
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: ElevatedButton(
                  onPressed: () => _confirm(selected),
                  child: const Text('Use this route'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CandidateRouteMap extends StatefulWidget {
  const _CandidateRouteMap({required this.candidate});

  final RouteCandidate candidate;

  @override
  State<_CandidateRouteMap> createState() => _CandidateRouteMapState();
}

class _CandidateRouteMapState extends State<_CandidateRouteMap> {
  GoogleMapViewController? _controller;

  @override
  void didUpdateWidget(covariant _CandidateRouteMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.candidate.routeToken != widget.candidate.routeToken) {
      _drawPolyline();
    }
  }

  Future<void> _drawPolyline() async {
    final controller = _controller;
    if (controller == null) return;
    await controller.clearPolylines();
    await controller.addPolylines([
      PolylineOptions(points: _decodePolyline(widget.candidate.encodedPolyline)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return GoogleMapsMapView(
      onViewCreated: (controller) {
        _controller = controller;
        _drawPolyline();
      },
    );
  }
}

/// Decodes a Google encoded polyline into map points (standard Google algorithm).
List<LatLng> _decodePolyline(String encoded) {
  final points = <LatLng>[];
  var index = 0;
  var lat = 0;
  var lng = 0;

  while (index < encoded.length) {
    var result = 0;
    var shift = 0;
    int b;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    lat += (result & 1) != 0 ? ~(result >> 1) : (result >> 1);

    result = 0;
    shift = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    lng += (result & 1) != 0 ? ~(result >> 1) : (result >> 1);

    points.add(LatLng(latitude: lat / 1e5, longitude: lng / 1e5));
  }
  return points;
}
