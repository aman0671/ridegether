import 'dart:math';

import 'package:flutter/material.dart';

import '../../../core/api/api_failure.dart';
import '../../android_auto/application/car_phone_setup_gate.dart';
import '../../navigation/application/current_location_provider.dart';
import '../data/ride_api.dart';
import '../domain/canonical_route.dart';

class RouteWaypointPickerSheet extends StatefulWidget {
  const RouteWaypointPickerSheet({
    super.key,
    required this.rideApi,
    this.rideId,
    this.routeVersion,
    this.currentLocationProvider,
    this.phoneSetupGate,
    this.initialWaypoint,
  }) : assert((rideId == null) == (routeVersion == null));

  final RideApi rideApi;
  final String? rideId;
  final int? routeVersion;
  final CurrentLocationProvider? currentLocationProvider;
  final CarPhoneSetupReadinessGate? phoneSetupGate;
  final RouteWaypoint? initialWaypoint;

  @override
  State<RouteWaypointPickerSheet> createState() =>
      _RouteWaypointPickerSheetState();
}

class _RouteWaypointPickerSheetState extends State<RouteWaypointPickerSheet> {
  final _queryController = TextEditingController();
  final _random = Random.secure();
  List<PlaceSuggestion> _suggestions = const [];
  final Map<String, PlaceDetails> _routePlaces = {};
  String? _sessionToken;
  String? _error;
  bool _busy = false;
  RouteWaypoint? _selectedWaypoint;
  RouteStopCategory _category = RouteStopCategory.other;
  int _dwellS = 0;
  final _notesController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedWaypoint = widget.initialWaypoint;
    _category = widget.initialWaypoint?.category ?? RouteStopCategory.other;
    _dwellS = widget.initialWaypoint?.dwellS ?? 0;
    _notesController.text = widget.initialWaypoint?.notes ?? '';
  }

  @override
  void dispose() {
    _queryController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  String _newSessionToken() => List<int>.generate(
    16,
    (_) => _random.nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();

  Future<void> _search() async {
    if (_busy) return;
    final query = _queryController.text.trim();
    if (query.isEmpty || query.length > 100) {
      setState(() => _error = 'Enter a search up to 100 characters.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _suggestions = const [];
      _routePlaces.clear();
    });
    try {
      final token = _sessionToken ??= _newSessionToken();
      List<PlaceSuggestion> suggestions;
      if (widget.rideId != null) {
        final readiness =
            await (widget.phoneSetupGate ??
                    CarPhoneSetupGate.permissionHandler())
                .readinessFor(CarPhoneSetupOperation.navigation);
        if (!readiness.allowed) {
          throw const CurrentLocationException('Complete setup on phone.');
        }
        final location =
            await (widget.currentLocationProvider ??
                    const CarCurrentLocationProvider())
                .getCurrentLocation();
        final places = await widget.rideApi.searchPlacesAlongRoute(
          rideId: widget.rideId!,
          expectedRouteVersion: widget.routeVersion!,
          input: query,
          originLat: location.latitude,
          originLng: location.longitude,
        );
        for (final place in places) {
          _routePlaces[place.placeId] = place;
        }
        suggestions = places
            .map((place) => (placeId: place.placeId, description: place.name))
            .toList();
      } else {
        suggestions = await widget.rideApi.searchPlaces(query, token);
      }
      if (!mounted) return;
      setState(() => _suggestions = suggestions.take(5).toList());
      if (suggestions.isEmpty) setState(() => _error = 'No places found.');
    } on ApiFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on CurrentLocationException catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Object {
      if (mounted) {
        setState(() => _error = 'Could not search places. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select(PlaceSuggestion suggestion) async {
    final token = _sessionToken;
    if (token == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final place =
          _routePlaces[suggestion.placeId] ??
          await widget.rideApi.getPlaceDetails(suggestion.placeId, token);
      if (!mounted) return;
      setState(
        () => _selectedWaypoint = RouteWaypoint(
          placeId: place.placeId,
          name: place.name,
          lat: place.lat,
          lng: place.lng,
          stopType: widget.rideId == null
              ? RouteStopType.plannedStop
              : RouteStopType.alongRouteStop,
        ),
      );
    } on ApiFailure catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } on Object {
      if (mounted) {
        setState(() => _error = 'Could not load this place. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      16,
      16,
      16,
      MediaQuery.viewInsetsOf(context).bottom + 16,
    ),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _selectedWaypoint?.name ??
                (widget.rideId == null ? 'Add a stop' : 'Search along route'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          if (_selectedWaypoint == null)
            TextField(
              controller: _queryController,
              maxLength: 100,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                labelText: 'Search for a place',
                suffixIcon: IconButton(
                  onPressed: _busy ? null : _search,
                  tooltip: 'Search places',
                  icon: const Icon(Icons.search_rounded),
                ),
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          for (final suggestion in _suggestions)
            if (_selectedWaypoint == null)
              ListTile(
                title: Text(suggestion.description),
                onTap: _busy ? null : () => _select(suggestion),
              ),
          if (_selectedWaypoint != null) ...[
            DropdownButtonFormField<RouteStopCategory>(
              key: const Key('stopCategoryField'),
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Category'),
              items: RouteStopCategory.values
                  .map(
                    (category) => DropdownMenuItem(
                      value: category,
                      child: Text(
                        '${category.name[0].toUpperCase()}${category.name.substring(1)}',
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (value) {
                if (value != null) setState(() => _category = value);
              },
            ),
            Text('Planned wait: ${(_dwellS / 60).ceil()} min'),
            Slider(
              key: const Key('stopDwellSlider'),
              value: _dwellS / 60,
              min: 0,
              max: 120,
              divisions: 120,
              label: '${(_dwellS / 60).ceil()} min',
              onChanged: (value) =>
                  setState(() => _dwellS = value.round() * 60),
            ),
            TextField(
              key: const Key('stopNotesField'),
              controller: _notesController,
              maxLength: 160,
              decoration: const InputDecoration(labelText: 'Notes'),
            ),
            FilledButton.icon(
              key: const Key('saveStopPlanButton'),
              icon: const Icon(Icons.check_rounded),
              label: const Text('Save stop'),
              onPressed: () {
                final stop = _selectedWaypoint!;
                Navigator.pop(
                  context,
                  RouteWaypoint(
                    placeId: stop.placeId,
                    name: stop.name,
                    lat: stop.lat,
                    lng: stop.lng,
                    stopType: stop.stopType,
                    category: _category,
                    dwellS: _dwellS,
                    notes: _notesController.text.trim(),
                    etaS: stop.etaS,
                  ),
                );
              },
            ),
          ],
        ],
      ),
    ),
  );
}
