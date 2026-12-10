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
import '../domain/ride_join_link.dart';
import 'ride_qr_scanner_screen.dart';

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
    this.initialCode,
  });

  final RideSessionController sessionController;
  final RiderAvatarRepository? avatarRepository;
  final RideApi? rideApi;
  final CarPreparedOperationController? preparedOperationController;
  final String? initialCode;

  @override
  State<JoinRideScreen> createState() => _JoinRideScreenState();
}

class _JoinRideScreenState extends State<JoinRideScreen> {
  final _codeController = TextEditingController();
  final _displayNameController = TextEditingController();
  String? _avatarError;
  String? _codeError;
  late final String _carDraftId = _newJoinDraftId();
  int _carDraftRevision = 0;
  bool _preparingForCar = false;
  bool _carDraftValidated = false;
  bool _carReady = false;
  String? _carRideLabel;
  String? _carError;
  bool _linkPreviewRequired = false;
  bool _linkPreviewLoading = false;
  int _linkPreviewRevision = 0;
  String? _linkPreview;
  String? _linkPreviewError;

  @override
  void initState() {
    super.initState();
    final initialCode = widget.initialCode;
    if (initialCode == null) return;
    _linkPreviewRequired = true;
    final normalized = RideJoinLink.normalizeRideCode(initialCode);
    if (normalized == null) {
      _linkPreviewError = 'This ride link is invalid.';
      return;
    }
    _codeController.text = normalized;
    unawaited(_previewLinkedRide());
  }

  @override
  void didUpdateWidget(covariant JoinRideScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final initialCode = widget.initialCode;
    if (initialCode == null || initialCode == oldWidget.initialCode) return;
    _linkPreviewRequired = true;
    final normalized = RideJoinLink.normalizeRideCode(initialCode);
    _codeController.text = normalized ?? '';
    _markCarDraftEdited(codeChanged: true);
    if (normalized == null) {
      _linkPreviewError = 'This ride link is invalid.';
      return;
    }
    unawaited(_previewLinkedRide());
  }

  String get _normalizedCode =>
      RideJoinLink.normalizeRideCode(_codeController.text) ?? '';

  bool get _canPrepareForCar =>
      widget.rideApi != null &&
      widget.preparedOperationController != null &&
      _normalizedCode.isNotEmpty &&
      _displayNameController.text.trim().isNotEmpty;

  void _markCarDraftEdited({bool codeChanged = false}) {
    final revision = ++_carDraftRevision;
    final controller = widget.preparedOperationController;
    if (codeChanged) _linkPreviewRevision++;
    if (mounted) {
      setState(() {
        _codeError = null;
        _carDraftValidated = false;
        _carReady = false;
        _carRideLabel = null;
        _carError = null;
        if (_linkPreviewRequired && codeChanged) {
          _linkPreview = null;
          _linkPreviewError = null;
          _linkPreviewLoading = false;
        }
      });
    }
    if (controller != null) {
      unawaited(controller.markDraftEdited(_carDraftId, revision));
    }
  }

  Future<void> _scanRideQr() async {
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(builder: (_) => const RideQrScannerScreen()),
    );
    if (!mounted || code == null) return;
    _linkPreviewRequired = true;
    _codeController.text = code;
    _markCarDraftEdited(codeChanged: true);
    unawaited(_previewLinkedRide());
  }

  Future<void> _previewLinkedRide() async {
    final revision = ++_linkPreviewRevision;
    final api = widget.rideApi;
    final code = RideJoinLink.normalizeRideCode(_normalizedCode);
    if (api == null || code == null) {
      setState(() => _linkPreviewError = 'Enter a valid ride code.');
      return;
    }
    setState(() {
      _linkPreviewLoading = true;
      _linkPreviewError = null;
      _linkPreview = null;
    });
    try {
      final ride = await api.previewRide(code);
      if (!mounted || revision != _linkPreviewRevision) return;
      if (ride.isEnded) {
        setState(() => _linkPreviewError = 'This ride has ended.');
      } else {
        setState(
          () => _linkPreview =
              '${ride.originName} to ${ride.destinationName} - '
              '${ride.isActive ? 'Ride in progress' : 'Waiting to start'}',
        );
      }
    } on ApiFailure catch (failure) {
      if (mounted && revision == _linkPreviewRevision) {
        setState(() => _linkPreviewError = failure.message);
      }
    } on Object {
      if (mounted && revision == _linkPreviewRevision) {
        setState(
          () => _linkPreviewError = 'Could not preview this ride. Try again.',
        );
      }
    } finally {
      if (mounted && revision == _linkPreviewRevision) {
        setState(() => _linkPreviewLoading = false);
      }
    }
  }

  Future<void> _prepareForAndroidAuto() async {
    final controller = widget.preparedOperationController;
    if (!_canPrepareForCar || controller == null || _preparingForCar) return;
    final revision = _carDraftRevision;
    setState(() {
      _preparingForCar = true;
      _carError = null;
    });
    try {
      final ride = await controller.validateJoinDraft(
        draftId: _carDraftId,
        revision: revision,
        payload: {
          'code': _normalizedCode,
          'displayName': _displayNameController.text.trim(),
        },
      );
      if (!mounted || revision != _carDraftRevision) return;
      setState(() {
        _carDraftValidated = true;
        _carRideLabel = ride.isActive
            ? 'Ride in progress'
            : 'Ride waiting to start';
      });
    } on ApiFailure catch (failure) {
      if (mounted && revision == _carDraftRevision) {
        setState(() => _carError = failure.message);
      }
    } on Object {
      if (mounted && revision == _carDraftRevision) {
        setState(() => _carError = 'Could not validate the ride. Try again.');
      }
    } finally {
      if (mounted) setState(() => _preparingForCar = false);
    }
  }

  Future<void> _continueOnAndroidAuto() async {
    final controller = widget.preparedOperationController;
    if (!_carDraftValidated || controller == null || _preparingForCar) return;
    final revision = _carDraftRevision;
    setState(() {
      _preparingForCar = true;
      _carError = null;
    });
    try {
      await controller.handoffToCar(
        expectedDraftId: _carDraftId,
        expectedRevision: revision,
      );
      if (mounted && revision == _carDraftRevision) {
        setState(() => _carReady = true);
      }
    } on Object {
      if (mounted && revision == _carDraftRevision) {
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
    if (_linkPreviewRequired && _linkPreview == null) return;
    if (_normalizedCode.isEmpty) {
      setState(() => _codeError = 'Enter a valid ride code.');
      return;
    }
    await widget.sessionController.join(
      _normalizedCode,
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
                  onChanged: (_) => _markCarDraftEdited(codeChanged: true),
                ),
                if (_codeError != null)
                  Text(
                    _codeError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                OutlinedButton.icon(
                  key: const Key('scanRideQrButton'),
                  onPressed: _scanRideQr,
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: const Text('Scan QR code'),
                ),
                if (_linkPreviewRequired) ...[
                  if (_linkPreview != null) Text(_linkPreview!),
                  if (_linkPreviewError != null)
                    Text(
                      _linkPreviewError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  OutlinedButton(
                    key: const Key('previewLinkedRideButton'),
                    onPressed: _linkPreviewLoading ? null : _previewLinkedRide,
                    child: Text(
                      _linkPreviewLoading ? 'Checking ride…' : 'Preview ride',
                    ),
                  ),
                ],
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
                  onPressed:
                      isLoading ||
                          (_linkPreviewRequired && _linkPreview == null)
                      ? null
                      : _join,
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
