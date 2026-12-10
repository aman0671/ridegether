import 'package:flutter/material.dart';

import '../../../core/api/api_failure.dart';
import '../../../core/widgets/brand_gradient_button.dart';
import '../../android_auto/application/car_prepared_operation_controller.dart';
import '../../android_auto/domain/car_prepared_operation.dart';
import '../data/ride_api.dart';
import '../domain/route_candidate.dart';
import 'route_candidate_picker.dart';

class CarCreateDraft {
  const CarCreateDraft({
    required this.draftId,
    required this.revision,
    required this.displayName,
    required this.originPlaceId,
    required this.originName,
    required this.originLat,
    required this.originLng,
    required this.destinationPlaceId,
    required this.destinationName,
    required this.destinationLat,
    required this.destinationLng,
    required this.travelMode,
    this.name,
    this.behindThresholdM = 800,
  });

  final String draftId;
  final int revision;
  final String displayName;
  final String? name;
  final String originPlaceId;
  final String originName;
  final double originLat;
  final double originLng;
  final String destinationPlaceId;
  final String destinationName;
  final double destinationLat;
  final double destinationLng;
  final String travelMode;
  final int behindThresholdM;

  Map<String, Object?> toPayload() => {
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
}

class CarCreateRouteScreen extends StatefulWidget {
  const CarCreateRouteScreen({
    super.key,
    required this.rideApi,
    required this.preparedOperationController,
    required this.draft,
  });

  final RideApi rideApi;
  final CarPreparedOperationController preparedOperationController;
  final CarCreateDraft draft;

  @override
  State<CarCreateRouteScreen> createState() => _CarCreateRouteScreenState();
}

class _CarCreateRouteScreenState extends State<CarCreateRouteScreen> {
  late final Future<List<RouteCandidate>> _candidates = widget.rideApi
      .previewRouteOptions(
        originPlaceId: widget.draft.originPlaceId,
        originName: widget.draft.originName,
        originLat: widget.draft.originLat,
        originLng: widget.draft.originLng,
        destinationPlaceId: widget.draft.destinationPlaceId,
        destinationName: widget.draft.destinationName,
        destinationLat: widget.draft.destinationLat,
        destinationLng: widget.draft.destinationLng,
        travelMode: widget.draft.travelMode,
      );
  int _selectedIndex = 0;
  bool _busy = false;
  bool _ready = false;
  String? _error;

  Future<void> _continue(List<RouteCandidate> candidates) async {
    if (_busy || candidates.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final selected = candidates[_selectedIndex.clamp(0, candidates.length - 1)];
    try {
      await widget.preparedOperationController.validateCreateDraft(
        draftId: widget.draft.draftId,
        revision: widget.draft.revision,
        payload: widget.draft.toPayload(),
        selectedRoute: selected,
        summary: CarPreparedSummary(
          title: 'Create ride',
          primaryText:
              '${widget.draft.originName} to ${widget.draft.destinationName}',
          secondaryText:
              '${(selected.durationS / 60).round()} min - '
              '${(selected.distanceM / 1000).toStringAsFixed(1)} km',
        ),
      );
      await widget.preparedOperationController.handoffToCar(
        expectedDraftId: widget.draft.draftId,
        expectedRevision: widget.draft.revision,
      );
      if (mounted) setState(() => _ready = true);
    } on ApiFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Object {
      if (mounted) {
        setState(() => _error = 'Could not prepare the ride. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Prepare for Android Auto')),
    body: FutureBuilder<List<RouteCandidate>>(
      future: _candidates,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          final error = snapshot.error;
          return Center(
            child: Text(
              error is ApiFailure
                  ? error.message
                  : 'Could not load routes. Please try again.',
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
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '${widget.draft.originName} to ${widget.draft.destinationName}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            RouteCandidatePicker(
              candidates: candidates,
              selectedIndex: _selectedIndex,
              onSelected: (index) => setState(() => _selectedIndex = index),
            ),
            const SizedBox(height: 16),
            if (_ready)
              const Text(
                'Ready on Android Auto',
                key: Key('androidAutoCreateReady'),
              )
            else
              BrandGradientButton(
                label: 'Continue on Android Auto',
                onPressed: _busy ? null : () => _continue(candidates),
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        );
      },
    ),
  );
}
