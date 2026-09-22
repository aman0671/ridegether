import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app.dart';
import '../../group_riding/data/rider_avatar_repository.dart';
import '../../group_riding/presentation/avatar_picker_field.dart';
import '../../../core/widgets/ambient_background.dart';
import '../../../core/widgets/brand_gradient_button.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../application/ride_session_controller.dart';

class JoinRideScreen extends StatefulWidget {
  const JoinRideScreen({
    super.key,
    required this.sessionController,
    this.avatarRepository,
  });

  final RideSessionController sessionController;
  final RiderAvatarRepository? avatarRepository;

  @override
  State<JoinRideScreen> createState() => _JoinRideScreenState();
}

class _JoinRideScreenState extends State<JoinRideScreen> {
  final _codeController = TextEditingController();
  final _displayNameController = TextEditingController();
  String? _avatarError;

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
                ),
                TextField(
                  key: const Key('joinDisplayNameField'),
                  controller: _displayNameController,
                  decoration: const InputDecoration(labelText: 'Display name'),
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
