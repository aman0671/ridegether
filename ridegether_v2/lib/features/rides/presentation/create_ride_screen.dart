import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import '../../android_auto/application/car_prepared_operation_controller.dart';
import '../../navigation/application/current_location_provider.dart';
import '../../group_riding/data/rider_avatar_repository.dart';
import '../../group_riding/presentation/avatar_picker_field.dart';
import '../application/ride_session_controller.dart';
import '../../../core/api/api_failure.dart';
import '../../../core/theme/ride_gether_colors.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../../../core/widgets/ambient_background.dart';
import '../../../core/widgets/brand_gradient_button.dart';
import '../data/ride_api.dart';
import 'car_create_route_screen.dart';

String _generateSessionToken() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class CreateRideScreen extends StatefulWidget {
  const CreateRideScreen({
    super.key,
    required this.rideApi,
    required this.sessionController,
    this.avatarRepository,
    this.currentLocationProvider,
    this.preparedOperationController,
  });

  final RideApi rideApi;
  final RideSessionController sessionController;
  final RiderAvatarRepository? avatarRepository;
  final CurrentLocationProvider? currentLocationProvider;
  final CarPreparedOperationController? preparedOperationController;

  @override
  State<CreateRideScreen> createState() => _CreateRideScreenState();
}

class _CreateRideScreenState extends State<CreateRideScreen> {
  final _displayNameController = TextEditingController();
  PlaceDetails? _origin;
  PlaceDetails? _destination;
  bool _isLocating = false;
  double? _biasLatitude;
  double? _biasLongitude;
  String? _locationError;
  String? _avatarError;
  String? _createdRideId;
  late final String _carDraftId = _generateSessionToken();
  int _carDraftRevision = 0;

  bool get _canCreate =>
      _displayNameController.text.trim().isNotEmpty &&
      _origin != null &&
      _destination != null;

  @override
  void initState() {
    super.initState();
    unawaited(_captureLocationBias());
  }

  CurrentLocationProvider get _locationProvider =>
      widget.currentLocationProvider ??
      const GeolocatorCurrentLocationProvider();

  bool _isValidLocation(DeviceLocation location) =>
      location.latitude.isFinite &&
      location.longitude.isFinite &&
      location.latitude >= -90 &&
      location.latitude <= 90 &&
      location.longitude >= -180 &&
      location.longitude <= 180;

  Future<void> _captureLocationBias() async {
    try {
      final location = await _locationProvider.getCurrentLocation();
      if (!mounted || !_isValidLocation(location)) return;
      setState(() {
        _biasLatitude = location.latitude;
        _biasLongitude = location.longitude;
      });
    } catch (_) {
      // Nearby results are an enhancement. Search remains available without it.
    }
  }

  Future<void> _useCurrentLocation() async {
    if (_isLocating) return;
    setState(() {
      _isLocating = true;
      _locationError = null;
    });
    try {
      final location = await _locationProvider.getCurrentLocation();
      if (!mounted) return;
      if (!_isValidLocation(location)) {
        throw const CurrentLocationException(
          'Could not get your current location. Please try again.',
        );
      }
      setState(() {
        _biasLatitude = location.latitude;
        _biasLongitude = location.longitude;
        _origin = (
          placeId: '',
          name: 'Current location',
          lat: location.latitude,
          lng: location.longitude,
        );
      });
      _markCarDraftEdited();
    } on CurrentLocationException catch (error) {
      if (mounted) setState(() => _locationError = error.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _locationError =
              'Could not get your current location. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  void _markCarDraftEdited() {
    final revision = ++_carDraftRevision;
    final controller = widget.preparedOperationController;
    if (controller != null) {
      unawaited(controller.markDraftEdited(_carDraftId, revision));
    }
  }

  void _prepareForAndroidAuto() {
    final origin = _origin;
    final destination = _destination;
    if (origin == null ||
        destination == null ||
        widget.preparedOperationController == null) {
      return;
    }
    context.push(
      '/create/android-auto',
      extra: CarCreateDraft(
        draftId: _carDraftId,
        revision: _carDraftRevision,
        displayName: _displayNameController.text.trim(),
        originPlaceId: origin.placeId,
        originName: origin.name,
        originLat: origin.lat,
        originLng: origin.lng,
        destinationPlaceId: destination.placeId,
        destinationName: destination.name,
        destinationLat: destination.lat,
        destinationLng: destination.lng,
        travelMode: 'TWO_WHEELER',
      ),
    );
  }

  Future<void> _create() async {
    final origin = _origin;
    final destination = _destination;
    if (origin == null || destination == null) return;

    final existingRide = widget.sessionController.state.ride;
    if (_createdRideId != null &&
        existingRide != null &&
        existingRide.id == _createdRideId &&
        !existingRide.isEnded) {
      await widget.sessionController.updateRideDetails(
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

      final updatedRide = widget.sessionController.state.ride;
      if (updatedRide != null &&
          updatedRide.id == _createdRideId &&
          widget.sessionController.state.status != RideSessionStatus.error) {
        final avatarRepository = widget.avatarRepository;
        context.push('/ride/${updatedRide.id}/routes');
        if (avatarRepository?.hasSelected == true) {
          unawaited(_uploadAvatar(avatarRepository!, updatedRide.id));
        }
      }
      return;
    }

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
      travelMode: 'TWO_WHEELER',
    );
    if (!mounted) return;

    final ride = widget.sessionController.state.ride;
    if (ride != null &&
        widget.sessionController.state.status != RideSessionStatus.error) {
      setState(() => _createdRideId = ride.id);
      final avatarRepository = widget.avatarRepository;
      avatarRepository?.beginSession();
      context.push('/ride/${ride.id}/routes');
      if (avatarRepository != null) {
        unawaited(_uploadAvatar(avatarRepository, ride.id));
      }
    }
  }

  Future<void> _uploadAvatar(
    RiderAvatarRepository repository,
    String rideId,
  ) async {
    try {
      await repository.uploadSelected(rideId);
    } catch (_) {
      RideGetherApp.showRootMessage(
        'Your ride is ready, but the profile photo was not uploaded.',
      );
    }
  }

  @override
  void dispose() {
    widget.avatarRepository?.removeSelected();
    _displayNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Create Ride')),
      body: AmbientBackground(
        child: ListenableBuilder(
          listenable: widget.sessionController,
          builder: (context, _) {
            final state = widget.sessionController.state;
            final isLoading = state.status == RideSessionStatus.loading;
            final isTablet = RideGetherSpacing.isTablet(context);

            final avatarSection = widget.avatarRepository == null
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AvatarPickerField(repository: widget.avatarRepository!),
                      if (_avatarError != null)
                        Text(
                          _avatarError!,
                          key: const Key('avatarUploadError'),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  );

            final fields = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('createDisplayNameField'),
                  controller: _displayNameController,
                  decoration: const InputDecoration(labelText: 'Display name'),
                  onChanged: (_) {
                    setState(() {});
                    _markCarDraftEdited();
                  },
                ),
                if (!isTablet && avatarSection != null) ...[
                  const SizedBox(height: RideGetherSpacing.lg),
                  avatarSection,
                ],
                const SizedBox(height: RideGetherSpacing.lg),
                _PlaceAutocompleteField(
                  key: const Key('createOriginField'),
                  label: 'Origin',
                  rideApi: widget.rideApi,
                  selectedPlace: _origin,
                  biasLatitude: _biasLatitude,
                  biasLongitude: _biasLongitude,
                  onSelected: (place) {
                    setState(() {
                      _origin = place;
                      _locationError = null;
                    });
                    _markCarDraftEdited();
                  },
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('useCurrentLocationButton'),
                    onPressed: _isLocating ? null : _useCurrentLocation,
                    icon: _isLocating
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location),
                    label: const Text('Use current location'),
                  ),
                ),
                if (_locationError != null)
                  Text(
                    _locationError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                const SizedBox(height: RideGetherSpacing.lg),
                _PlaceAutocompleteField(
                  key: const Key('createDestinationField'),
                  label: 'Destination',
                  rideApi: widget.rideApi,
                  selectedPlace: _destination,
                  biasLatitude: _biasLatitude,
                  biasLongitude: _biasLongitude,
                  onSelected: (place) {
                    setState(() => _destination = place);
                    _markCarDraftEdited();
                  },
                ),
                const SizedBox(height: RideGetherSpacing.xxl),
                BrandGradientButton(
                  label: 'Create Ride',
                  onPressed: !isLoading && _canCreate ? _create : null,
                ),
                if (widget.preparedOperationController != null) ...[
                  const SizedBox(height: RideGetherSpacing.md),
                  OutlinedButton(
                    key: const Key('prepareCreateForAndroidAutoButton'),
                    onPressed: !isLoading && _canCreate
                        ? _prepareForAndroidAuto
                        : null,
                    child: const Text('Prepare for Android Auto'),
                  ),
                ],
                if (state.status == RideSessionStatus.error) ...[
                  const SizedBox(height: RideGetherSpacing.lg),
                  Text(
                    state.errorMessage ?? '',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            );

            final content = isTablet && avatarSection != null
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 2, child: fields),
                      const SizedBox(width: RideGetherSpacing.xxl),
                      SizedBox(width: 240, child: avatarSection),
                    ],
                  )
                : fields;

            return Padding(
              padding: EdgeInsets.all(RideGetherSpacing.screenMargin(context)),
              child: ListView(children: [content]),
            );
          },
        ),
      ),
    );
  }
}

class _PlaceAutocompleteField extends StatefulWidget {
  const _PlaceAutocompleteField({
    super.key,
    required this.label,
    required this.rideApi,
    required this.selectedPlace,
    required this.onSelected,
    this.biasLatitude,
    this.biasLongitude,
  });

  final String label;
  final RideApi rideApi;
  final PlaceDetails? selectedPlace;
  final ValueChanged<PlaceDetails?> onSelected;
  final double? biasLatitude;
  final double? biasLongitude;

  @override
  State<_PlaceAutocompleteField> createState() =>
      _PlaceAutocompleteFieldState();
}

class _PlaceAutocompleteFieldState extends State<_PlaceAutocompleteField> {
  static const _debounceDuration = Duration(milliseconds: 300);
  static const _minQueryLength = 3;

  final _controller = TextEditingController();
  Timer? _debounce;
  List<PlaceSuggestion> _suggestions = [];
  String _sessionToken = _generateSessionToken();
  String? _error;
  int _revision = 0;

  @override
  void didUpdateWidget(covariant _PlaceAutocompleteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final selectedPlace = widget.selectedPlace;
    if (selectedPlace != oldWidget.selectedPlace &&
        selectedPlace != null &&
        selectedPlace.placeId.isEmpty) {
      _controller.text = selectedPlace.name;
      _suggestions = [];
      _error = null;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String input) {
    _debounce?.cancel();
    final revision = ++_revision;
    widget.onSelected(null);
    setState(() {
      _error = null;
      _suggestions = [];
    });
    if (input.trim().length < _minQueryLength) return;
    _debounce = Timer(_debounceDuration, () async {
      try {
        final suggestions = await widget.rideApi.searchPlaces(
          input,
          _sessionToken,
          biasLatitude: widget.biasLatitude,
          biasLongitude: widget.biasLongitude,
        );
        if (mounted && revision == _revision) {
          setState(() => _suggestions = suggestions);
        }
      } on ApiFailure catch (failure) {
        if (mounted && revision == _revision) {
          setState(() => _error = failure.message);
        }
      }
    });
  }

  Future<void> _select(PlaceSuggestion suggestion) async {
    _debounce?.cancel();
    final revision = ++_revision;
    try {
      final place = await widget.rideApi.getPlaceDetails(
        suggestion.placeId,
        _sessionToken,
      );
      if (!mounted || revision != _revision) return;
      _controller.text = suggestion.description;
      setState(() {
        _suggestions = [];
        _error = null;
      });
      _sessionToken = _generateSessionToken();
      widget.onSelected(place);
    } on ApiFailure catch (failure) {
      if (mounted && revision == _revision) {
        setState(() => _error = failure.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _controller,
          decoration: InputDecoration(
            labelText: widget.label,
            errorText: _error,
            errorMaxLines: 3,
          ),
          onChanged: _onChanged,
        ),
        if (_suggestions.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(top: 4),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (index, suggestion) in _suggestions.indexed) ...[
                  if (index > 0)
                    Divider(height: 1, color: RideGetherColors.borderSubtle),
                  ListTile(
                    dense: true,
                    title: Text(suggestion.description),
                    onTap: () => _select(suggestion),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
