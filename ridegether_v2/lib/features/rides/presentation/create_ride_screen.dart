import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../application/ride_session_controller.dart';
import '../data/ride_api.dart';

String _generateSessionToken() {
  final random = Random.secure();
  return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

class CreateRideScreen extends StatefulWidget {
  const CreateRideScreen({super.key, required this.rideApi, required this.sessionController});

  final RideApi rideApi;
  final RideSessionController sessionController;

  @override
  State<CreateRideScreen> createState() => _CreateRideScreenState();
}

class _CreateRideScreenState extends State<CreateRideScreen> {
  final _displayNameController = TextEditingController();
  final _sessionToken = _generateSessionToken();
  PlaceDetails? _origin;
  PlaceDetails? _destination;

  bool get _canCreate =>
      _displayNameController.text.trim().isNotEmpty && _origin != null && _destination != null;

  Future<void> _create() async {
    final origin = _origin;
    final destination = _destination;
    if (origin == null || destination == null) return;

    await widget.sessionController.createRide(
      displayName: _displayNameController.text.trim(),
      originPlaceId: origin.placeId,
      originName: origin.name,
      originLat: origin.lat,
      originLng: origin.lng,
      destinationPlaceId: destination.placeId,
      destinationName: destination.name,
      destinationLat: destination.lat,
      destinationLng: destination.lng,
    );
    if (!mounted) return;

    final ride = widget.sessionController.state.ride;
    if (ride != null) {
      context.go('/ride/${ride.id}/routes');
    }
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create Ride')),
      body: ListenableBuilder(
        listenable: widget.sessionController,
        builder: (context, _) {
          final state = widget.sessionController.state;
          final isLoading = state.status == RideSessionStatus.loading;
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const Key('createDisplayNameField'),
                  controller: _displayNameController,
                  decoration: const InputDecoration(labelText: 'Display name'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
                _PlaceAutocompleteField(
                  key: const Key('createOriginField'),
                  label: 'Origin',
                  rideApi: widget.rideApi,
                  sessionToken: _sessionToken,
                  onSelected: (place) => setState(() => _origin = place),
                ),
                const SizedBox(height: 16),
                _PlaceAutocompleteField(
                  key: const Key('createDestinationField'),
                  label: 'Destination',
                  rideApi: widget.rideApi,
                  sessionToken: _sessionToken,
                  onSelected: (place) => setState(() => _destination = place),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: !isLoading && _canCreate ? _create : null,
                  child: const Text('Create Ride'),
                ),
                if (state.status == RideSessionStatus.error) ...[
                  const SizedBox(height: 16),
                  Text(state.errorMessage ?? '', style: const TextStyle(color: Colors.red)),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PlaceAutocompleteField extends StatefulWidget {
  const _PlaceAutocompleteField({
    super.key,
    required this.label,
    required this.rideApi,
    required this.sessionToken,
    required this.onSelected,
  });

  final String label;
  final RideApi rideApi;
  final String sessionToken;
  final ValueChanged<PlaceDetails> onSelected;

  @override
  State<_PlaceAutocompleteField> createState() => _PlaceAutocompleteFieldState();
}

class _PlaceAutocompleteFieldState extends State<_PlaceAutocompleteField> {
  static const _debounceDuration = Duration(milliseconds: 300);
  static const _minQueryLength = 3;

  final _controller = TextEditingController();
  Timer? _debounce;
  List<PlaceSuggestion> _suggestions = [];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String input) {
    _debounce?.cancel();
    if (input.length < _minQueryLength) {
      setState(() => _suggestions = []);
      return;
    }
    _debounce = Timer(_debounceDuration, () async {
      final suggestions = await widget.rideApi.searchPlaces(input, widget.sessionToken);
      if (mounted) setState(() => _suggestions = suggestions);
    });
  }

  Future<void> _select(PlaceSuggestion suggestion) async {
    final place = await widget.rideApi.getPlaceDetails(suggestion.placeId, widget.sessionToken);
    if (!mounted) return;
    _controller.text = suggestion.description;
    setState(() => _suggestions = []);
    widget.onSelected(place);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          decoration: InputDecoration(labelText: widget.label),
          onChanged: _onChanged,
        ),
        for (final suggestion in _suggestions)
          ListTile(
            dense: true,
            title: Text(suggestion.description),
            onTap: () => _select(suggestion),
          ),
      ],
    );
  }
}
