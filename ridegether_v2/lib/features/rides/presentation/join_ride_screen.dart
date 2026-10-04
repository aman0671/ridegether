import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import '../../../core/api/api_failure.dart';
import '../../android_auto/application/car_prepared_operation_controller.dart';
import '../../group_riding/data/rider_avatar_repository.dart';
import '../../group_riding/presentation/avatar_picker_field.dart';
import '../../../core/widgets/ambient_background.dart';
import '../../../core/widgets/brand_gradient_button.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../application/ride_session_controller.dart';
import '../data/ride_api.dart';

String _newJoinDraftId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class JoinRideScreen extends StatefulWidget {
  const JoinRideScreen({
    super.key,
    required this.sessionController,
    this.avatarRepository,
    this.rideApi,
    this.preparedOperationController,
  });

  final RideSessionController sessionController;
  final RiderAvatarRepository? avatarRepository;
  final RideApi? rideApi;
  final CarPreparedOperationController? preparedOperationController;

  @override
  State<JoinRideScreen> createState() => _JoinRideScreenState();
}

class _JoinRideScreenState extends State<JoinRideScreen> {
  final _codeController = TextEditingController();
  final _displayNameController = TextEditingController();
  String? _avatarError;
  late final String _carDraftId = _newJoinDraftId();
  int _carDraftRevision = 0;
  bool _preparingForCar = false;
  bool _carDraftValidated = false;
  bool _carReady = false;
  String? _carRideLabel;
  String? _carError;

  String get _normalizedCode {
    final compact = _codeController.text.toUpperCase().replaceAll(
      RegExp(r'[^A-Z0-9]'),
      '',
    );
    if (compact.length == 8) {
      return '${compact.substring(0, 4)}-${compact.substring(4)}';
    }
    return _codeController.text.trim().toUpperCase();
  }

  bool get _canPrepareForCar =>
      widget.rideApi != null &&
      widget.preparedOperationController != null &&
      _normalizedCode.isNotEmpty &&
      _displayNameController.text.trim().isNotEmpty;

  void _markCarDraftEdited() {
    final revision = ++_carDraftRevision;
    final controller = widget.preparedOperationController;
    if (mounted) {
      setState(() {
        _carDraftValidated = false;
        _carReady = false;
        _carRideLabel = null;
        _carError = null;
      });
    }
    if (controller != null) {
      unawaited(controller.markDraftEdited(_carDraftId, revision));
    }
  }

  Future<void> _prepareForAndroidAuto() async {
    final controller = widget.preparedOperationController;
    if (!_canPrepareForCar || controller == null || _preparingForCar) return;
    setState(() {
      _preparingForCar = true;
      _carError = null;
    });
    try {
      final ride = await controller.validateJoinDraft(
        draftId: _carDraftId,
        revision: _carDraftRevision,
        payload: {
          'code': _normalizedCode,
          'displayName': _displayNameController.text.trim(),
        },
      );
      if (!mounted) return;
      setState(() {
        _carDraftValidated = true;
        _carRideLabel = ride.isActive
            ? 'Ride in progress'
            : 'Ride waiting to start';
      });
    } on ApiFailure catch (failure) {
      if (mounted) setState(() => _carError = failure.message);
    } on Object {
      if (mounted) {
        setState(() => _carError = 'Could not validate the ride. Try again.');
      }
    } finally {
      if (mounted) setState(() => _preparingForCar = false);
    }
  }

  Future<void> _continueOnAndroidAuto() async {
    final controller = widget.preparedOperationController;
    if (!_carDraftValidated || controller == null || _preparingForCar) return;
    setState(() {
      _preparingForCar = true;
      _carError = null;
    });
    try {
      await controller.handoffToCar();
      if (mounted) setState(() => _carReady = true);
    } on Object {
      if (mounted) {
        setState(() => _carError = 'Could not send the ride to Android Auto.');
      }
    } finally {
      if (mounted) setState(() => _preparingForCar = false);
    }
  }

  @override
  void dispose() {
    widget.avatarRepository?.removeSelected();
    _codeController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    await widget.sessionController.join(
      _codeController.text.trim(),
      _displayNameController.text.trim(),
    );
    if (!mounted) return;

    final state = widget.sessionController.state;
    final ride = state.ride;
    if (ride == null) return;
    final avatarRepository = widget.avatarRepository;
    avatarRepository?.beginSession();
    switch (state.status) {
      case RideSessionStatus.waitingRoom:
        context.go('/ride/${ride.id}/waiting');
      case RideSessionStatus.activeRide:
        context.go('/ride/${ride.id}/live');
      default:
        break;
    }
    if (avatarRepository != null) {
      unawaited(_uploadAvatar(avatarRepository, ride.id));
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
        'You joined the ride, but the profile photo was not uploaded.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Join Ride')),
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
                  key: const Key('joinCodeField'),
                  controller: _codeController,
                  decoration: const InputDecoration(labelText: 'Ride code'),
                  onChanged: (_) => _markCarDraftEdited(),
                ),
                TextField(
                  key: const Key('joinDisplayNameField'),
                  controller: _displayNameController,
                  decoration: const InputDecoration(labelText: 'Display name'),
                  onChanged: (_) => _markCarDraftEdited(),
                ),
                if (!isTablet && avatarSection != null) ...[
                  const SizedBox(height: RideGetherSpacing.lg),
                  avatarSection,
                ],
                const SizedBox(height: RideGetherSpacing.lg),
                BrandGradientButton(
                  label: 'Join',
                  onPressed: isLoading ? null : _join,
                ),
                if (widget.preparedOperationController != null) ...[
                  const SizedBox(height: RideGetherSpacing.md),
                  if (!_carDraftValidated)
                    OutlinedButton(
                      key: const Key('prepareJoinForAndroidAutoButton'),
                      onPressed: !_preparingForCar && _canPrepareForCar
                          ? _prepareForAndroidAuto
                          : null,
                      child: const Text('Prepare for Android Auto'),
                    )
                  else ...[
                    if (_carRideLabel != null) Text(_carRideLabel!),
                    const SizedBox(height: RideGetherSpacing.sm),
                    if (_carReady)
                      const Text(
                        'Ready on Android Auto',
                        key: Key('androidAutoJoinReady'),
                      )
                    else
                      OutlinedButton(
                        onPressed: _preparingForCar
                            ? null
                            : _continueOnAndroidAuto,
                        child: const Text('Continue on Android Auto'),
                      ),
                  ],
                  if (_carError != null) ...[
                    const SizedBox(height: RideGetherSpacing.sm),
                    Text(
                      _carError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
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
