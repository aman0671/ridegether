import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:google_navigation_flutter/google_navigation_flutter.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../group_riding/application/group_ride_controller.dart';
import '../../group_riding/application/live_state_publisher.dart';
import '../../group_riding/data/realtime_ride_channel.dart';
import '../../group_riding/data/rider_avatar_repository.dart';
import '../../group_riding/domain/live_rider_state.dart';
import '../../group_riding/domain/rider_marker_state.dart';
import '../../group_riding/presentation/google_group_overlay_controller.dart';
import '../../group_riding/presentation/rider_marker_renderer.dart';
import '../application/navigation_service.dart';
import '../application/navigation_session_controller.dart';
import '../application/location_permission_service.dart';
import '../domain/navigation_status.dart';
import '../domain/navigation_gps_health.dart';
import '../domain/navigation_progress_sample.dart';
import '../infrastructure/google_navigation_host.dart';
import '../infrastructure/google_navigation_service.dart';
import '../../rides/domain/canonical_route.dart';
import '../../rides/application/ride_session_controller.dart';
import '../../rides/data/ride_api.dart';
import '../../rides/domain/ride_join_link.dart';
import '../../rides/domain/ride_location_snapshot.dart';
import '../../rides/domain/ride_member.dart';
import '../../rides/domain/ride_route_progress.dart';
import '../../ride_events/domain/ride_event.dart';
import '../../ride_alerts/application/ride_alert_coordinator.dart';
import '../../ride_alerts/application/ride_alert_platform.dart';
import '../../ride_alerts/application/ride_alert_runtime_controller.dart';
import '../../ride_alerts/infrastructure/android_auto_ride_projection.dart';
import '../../../core/theme/ride_gether_colors.dart';
import '../../../core/theme/ride_gether_spacing.dart';
import '../../../core/widgets/brand_danger_button.dart';
import '../../../core/widgets/brand_gradient_button.dart';
import '../../../core/widgets/brand_icon_chip.dart';
import '../../../core/widgets/responsive_dialog_width.dart';
import 'background_location_disclosure.dart';

void _debugLog(String message) {
  if (kDebugMode) debugPrint(message);
}

typedef LiveChannelFactory = RealtimeRideChannel Function({
  required String rideId,
  required String memberId,
});

typedef LivePublisherFactory = LiveStatePublisher Function({
  required String rideId,
  required String memberId,
  required RealtimeRideChannel channel,
  required LiveStateSnapshotPublisher snapshots,
});

typedef LiveGroupControllerFactory = GroupRideController Function({
  required String myMemberId,
  required List<RideMember> members,
  required List<RideLocationSnapshot> snapshots,
  required Stream<LiveRiderState> remoteStates,
  required Stream<RideChannelConnectionState> connectionStates,
});

typedef LiveOverlayFactory = GoogleGroupOverlayController Function({
  required GroupMarkerMap map,
  required Future<ByteData> Function(RiderMarkerState state) render,
  required String myMemberId,
});

typedef NavigationHostBuilder = Widget Function(
  String? mapId,
  ValueChanged<GoogleNavigationViewController> onViewCreated,
);

/// Shared by the phone's custom-message field and the car's voice-reply rule.
const _customMessageMaxLength = 120;
const _messageBannerDuration = Duration(seconds: 5);

typedef LiveAuthStateStreamFactory = Stream<AuthState> Function();

typedef LiveAvatarSessionCacheClearer = void Function();
typedef LocationServiceEnabledCheck = Future<bool> Function();
typedef OpenLocationSettings = Future<bool> Function();

class LiveNavigationScreen extends StatefulWidget {
  const LiveNavigationScreen({
    super.key,
    required this.route,
    this.mapId,
    this.joinCode,
    this.riderCount = 1,
    this.navigationService,
    this.permissionService,
    this.rideActions,
    this.sessionController,
    this.alertRuntimeController,
    this.rideId,
    this.members = const [],
    this.currentMemberId,
    this.snapshots = const [],
    this.events = const [],
    this.rideApi,
    this.supabaseClient,
    this.avatarRepository,
    this.alertPlatform,
    this.authStateStreamFactory,
    this.avatarSessionCacheClearer,
    this.channelFactory,
    this.publisherFactory,
    this.groupControllerFactory,
    this.overlayFactory,
    this.navigationHostBuilder,
    this.locationServiceEnabledCheck,
    this.openLocationSettings,
    this.requestBackgroundLocationDisclosure,
    this.routeProgress,
    this.onWaypointArrival,
    this.terminalRideExitRequested = false,
  });
  final CanonicalRoute route;
  final String? mapId;
  final String? joinCode;
  final int riderCount;
  final NavigationService? navigationService;
  final LocationPermissionService? permissionService;
  final Widget? rideActions;
  final RideSessionController? sessionController;
  final RideAlertRuntimeController? alertRuntimeController;
  final String? rideId;
  final List<RideMember> members;
  final String? currentMemberId;
  final List<RideLocationSnapshot> snapshots;
  final List<RideEvent> events;
  final RideApi? rideApi;
  final SupabaseClient? supabaseClient;
  final RiderAvatarRepository? avatarRepository;
  final RideAlertPlatform? alertPlatform;
  final LiveAuthStateStreamFactory? authStateStreamFactory;
  final LiveAvatarSessionCacheClearer? avatarSessionCacheClearer;
  final LiveChannelFactory? channelFactory;
  final LivePublisherFactory? publisherFactory;
  final LiveGroupControllerFactory? groupControllerFactory;
  final LiveOverlayFactory? overlayFactory;
  final NavigationHostBuilder? navigationHostBuilder;
  final LocationServiceEnabledCheck? locationServiceEnabledCheck;
  final OpenLocationSettings? openLocationSettings;
  final RequestBackgroundLocationDisclosure?
  requestBackgroundLocationDisclosure;
  final RideRouteProgress? routeProgress;
  final ValueChanged<NavigationWaypointArrival>? onWaypointArrival;
  final bool terminalRideExitRequested;
  @override
  State<LiveNavigationScreen> createState() => _LiveNavigationScreenState();
}

class _LiveNavigationScreenState extends State<LiveNavigationScreen> {
  NavigationSessionController? _controller;
  StreamSubscription<NavigationStatus>? _subscription;
  StreamSubscription<NavigationProgressSample>? _progressSubscription;
  StreamSubscription<NavigationGpsHealth>? _gpsHealthSubscription;
  StreamSubscription<NavigationWaypointArrival>? _waypointArrivalSubscription;
  RealtimeRideChannel? _channel;
  bool _ownsChannel = false;
  LiveStatePublisher? _publisher;
  GroupRideController? _groupController;
  GoogleGroupOverlayController? _overlay;
  GoogleNavigationViewController? _mapController;
  StreamSubscription<Object>? _publisherErrorSubscription;
  StreamSubscription<RideChannelConnectionState>? _connectionSubscription;
  StreamSubscription<List<RiderMarkerState>>? _markerSubscription;
  StreamSubscription<String?>? _groupMessageSubscription;
  StreamSubscription<RideEvent>? _rideEventSubscription;
  StreamSubscription<RideEventAcknowledgement>?
  _rideAcknowledgementSubscription;
  StreamSubscription<void>? _membershipChangeSubscription;
  StreamSubscription<LiveRiderState>? _remoteStateSubscription;
  RideAlertCoordinator? _alertCoordinator;
  bool _ownsAlertCoordinator = false;
  StreamSubscription<RideAlertState>? _alertStateSubscription;
  StreamSubscription<RideAlertAction>? _alertActionSubscription;
  GoogleMapsAutoViewController? _autoController;
  AndroidAutoRideProjection? _autoProjection;
  bool _carAvailable = false;
  final _eventsById = <String, RideEvent>{};
  final _chatMessages = ValueNotifier<List<RideEvent>>(const []);
  List<RiderMarkerState> _lastMarkerStates = const [];
  bool _eventActionPending = false;
  NavigationProgressSample? _latestProgressSample;
  Timer? _messageBannerTimer;
  String? _visibleMessageId;
  Completer<NavigationSessionController> _controllerReady = Completer();
  Future<void>? _groupStartFuture;
  Future<void>? _groupTeardownFuture;
  Future<void>? _recoveryTail;
  int _groupGeneration = 0;
  Future<void>? _teardownFuture;
  bool _terminalTeardownRequested = false;
  NavigationStatus _status = NavigationStatus.idle;
  String? _error;
  String? _groupError;
  NavigationErrorCode? _errorCode;
  NavigationDiagnostics? _diagnostics;
  bool _restarting = false;
  bool _groupReady = false;
  bool _disposed = false;
  bool _signedOut = false;
  bool _authRecoveryPending = false;
  bool _navigationAudioMuted = true;
  bool _requestedNavigationAudioMuted = true;
  int _navigationAudioRequest = 0;
  NavigationGpsHealth _gpsHealth = NavigationGpsHealth.unknown;
  bool _locationServiceOff = false;
  bool _safetyNoticeShown = false;
  int _authGeneration = 0;
  StreamSubscription<AuthState>? _authSubscription;

  @override
  void initState() {
    super.initState();
    _mergeRideEvents(widget.events, notify: false);
    if (widget.alertPlatform != null) {
      try {
        final autoController = GoogleMapsAutoViewController();
        _autoController = autoController;
        autoController.listenForAutoScreenAvailibilityChangedEvent((event) {
          _carAvailable = event.isAvailable;
          if (event.isAvailable) {
            unawaited(_autoProjection?.attach());
          } else {
            unawaited(_autoProjection?.detach());
          }
        });
        unawaited(_readInitialCarAvailability(autoController));
      } catch (error) {
        // No Android Auto/CarPlay host platform is registered (e.g. widget
        // tests, or a device without the plugin). Phone alerts still work.
        _debugLog('Android Auto surface unavailable: $error');
      }
    }
    final authStates =
        widget.authStateStreamFactory?.call() ??
        widget.supabaseClient?.auth.onAuthStateChange;
    _authSubscription = authStates?.listen(
      _handleAuthState,
      onError: (Object error, StackTrace stackTrace) {
        _debugLog('Live rider auth stream failed: $error');
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_start());
        unawaited(_startGroupLifecycle());
      }
    });
  }

  Future<void> _replaceNavigationRoute(CanonicalRoute route) async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.replaceCanonicalRoute(route);
      if (!mounted) return;
      setState(() {
        _status = controller.currentStatus;
        _error = null;
        _errorCode = null;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is NavigationException
            ? error.userMessage
            : 'Could not load the updated group route. Refresh the ride.';
        _errorCode = error is NavigationException ? error.code : null;
      });
    }
  }

  Future<void> _continueAfterGroupStop() async {
    final controller = _controller;
    if (controller == null ||
        _disposed ||
        controller.currentStatus == NavigationStatus.guidanceStopped) {
      return;
    }
    try {
      await controller.continueToNextWaypoint();
      if (mounted) {
        setState(() {
          _error = null;
          _errorCode = null;
        });
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is NavigationException
            ? error.userMessage
            : 'Could not continue to the next group stop. Refresh navigation.';
        _errorCode = error is NavigationException ? error.code : null;
      });
    }
  }

  Future<void> _readInitialCarAvailability(
    GoogleMapsAutoViewController controller,
  ) async {
    try {
      final available = await controller.isAutoScreenAvailable();
      if (_disposed) return;
      _carAvailable = available;
      if (available) await _autoProjection?.attach();
    } on Object catch (error) {
      _debugLog('Android Auto availability check failed: $error');
    }
  }

  Future<void> _start() async {
    if (_restarting) return;
    _restarting = true;
    _controllerReady = Completer();
    try {
      await _publisher?.stop();
    } catch (error) {
      _debugLog('Live rider publisher restart failed: $error');
    }
    await _subscription?.cancel();
    await _progressSubscription?.cancel();
    await _gpsHealthSubscription?.cancel();
    await _waypointArrivalSubscription?.cancel();
    _gpsHealthSubscription = null;
    _progressSubscription = null;
    _waypointArrivalSubscription = null;
    _latestProgressSample = null;
    await _controller?.dispose();
    _controller = null;
    if (!mounted) return;
    setState(() {
      _error = null;
      _errorCode = null;
      _diagnostics = null;
      _status = NavigationStatus.requestingPermission;
      _gpsHealth = NavigationGpsHealth.unknown;
      _locationServiceOff = false;
    });
    final controller = NavigationSessionController(
      navigationService: widget.navigationService ?? GoogleNavigationService(),
      permissionService:
          widget.permissionService ??
          LocationPermissionService.permissionHandler(),
      requestBackgroundLocationDisclosure:
          widget.requestBackgroundLocationDisclosure ??
          () => BackgroundLocationDisclosure.show(context),
      route: widget.route,
      initialAudioMuted: _navigationAudioMuted,
    );
    _controller = controller;
    _controllerReady.complete(controller);
    _subscription = controller.statuses.listen((status) {
      if (mounted) setState(() => _status = status);
    });
    _gpsHealth = controller.currentGpsHealth;
    _gpsHealthSubscription = controller.gpsHealth.listen(_handleGpsHealth);
    _waypointArrivalSubscription = controller.waypointArrivals.listen((
      arrival,
    ) {
      widget.onWaypointArrival?.call(arrival);
    });
    _progressSubscription = controller.progressSamples.listen((sample) {
      _latestProgressSample = sample;
      final values = _authoritativeValues;
      if (values != null) {
        unawaited(
          _alertCoordinator?.updateLocations([
            RideLocationSnapshot(
              rideId: values.rideId,
              memberId: values.memberId,
              latitude: sample.location.latitude,
              longitude: sample.location.longitude,
              recordedAt: sample.location.recordedAt ?? DateTime.now().toUtc(),
              speedMps: sample.location.speedMps,
              headingDeg: sample.location.headingDeg,
              accuracyM: sample.location.accuracyM,
              routeProgressM: sample.routeProgressM,
              navigationState: sample.navigationState.name,
              routeVersion: sample.routeVersion,
            ),
          ]),
        );
      }
    });
    try {
      await Future.wait<void>([
        controller.start(),
        if (_groupReady && _groupIsConfigured)
          () async {
            if (await controller.permissionReady &&
                mounted &&
                identical(_controller, controller)) {
              _publisher?.start(controller.progressSamples);
            }
          }(),
      ], eagerError: true);
      if (await controller.permissionReady) _showRouteSafetyNotice();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is NavigationException
              ? error.userMessage
              : 'Unexpected navigation failure: ${error.runtimeType}: $error';
          _errorCode = error is NavigationException ? error.code : null;
          _diagnostics = error is NavigationException
              ? error.diagnostics
              : null;
        });
      }
    } finally {
      _restarting = false;
    }
  }

  void _showRouteSafetyNotice() {
    if (!mounted || _safetyNoticeShown) return;
    _safetyNoticeShown = true;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 6),
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(16, 16, 16, 96),
          content: Text(
            'Routes may not reflect every restriction. '
            'Follow local signs and traffic rules.',
          ),
        ),
      );
  }

  bool get _groupIsConfigured {
    if (_signedOut || _authRecoveryPending) return false;
    final session = widget.sessionController;
    if (session != null) {
      return session.state.status == RideSessionStatus.activeRide ||
          (widget.terminalRideExitRequested &&
              session.state.status != RideSessionStatus.ended &&
              session.state.ride != null);
    }
    return widget.rideId != null && widget.currentMemberId != null;
  }

  void _handleAuthState(AuthState state) {
    if (_disposed) return;
    if (state.event == AuthChangeEvent.signedOut) {
      _signedOut = true;
      _authRecoveryPending = false;
      _authGeneration++;
      unawaited(_stopGroupLifecycle());
      return;
    }
    if (state.event == AuthChangeEvent.signedIn && _signedOut) {
      final generation = ++_authGeneration;
      _authRecoveryPending = true;
      unawaited(_restartAfterSignIn(generation));
    }
  }

  Future<void> _restartAfterSignIn(int generation) async {
    await _stopGroupLifecycle();
    final session = widget.sessionController;
    if (session == null || _disposed || generation != _authGeneration) return;
    try {
      await session.refresh();
    } catch (error) {
      _debugLog('Live rider sign-in refresh failed: $error');
      return;
    }
    if (_disposed || generation != _authGeneration) return;
    final state = session.state;
    final authorized =
        state.status == RideSessionStatus.activeRide &&
        state.ride != null &&
        state.myMemberId != null;
    if (!authorized) {
      _authRecoveryPending = false;
      return;
    }
    _signedOut = false;
    _authRecoveryPending = false;
    await _startGroupLifecycle();
  }

  ({
    String rideId,
    String memberId,
    List<RideMember> members,
    List<RideLocationSnapshot> snapshots,
    List<RideEvent> events,
  })?
  get _authoritativeValues {
    final session = widget.sessionController;
    if (session != null) {
      final state = session.state;
      final ride = state.ride;
      final myMemberId = state.myMemberId;
      if (ride == null || myMemberId == null) return null;
      return (
        rideId: ride.id,
        memberId: myMemberId,
        members: state.members,
        snapshots: state.locations,
        events: state.events,
      );
    }
    final rideId = widget.rideId;
    final memberId = widget.currentMemberId;
    if (rideId == null || memberId == null) return null;
    return (
      rideId: rideId,
      memberId: memberId,
      members: widget.members,
      snapshots: widget.snapshots,
      events: widget.events,
    );
  }

  Future<void> _startGroupLifecycle() {
    if (!_groupIsConfigured || _groupController != null) {
      return Future<void>.value();
    }
    final pending = _groupStartFuture;
    if (pending != null) return pending;
    late final Future<void> start;
    start = _startGroupLifecycleInternal().whenComplete(() {
      if (identical(_groupStartFuture, start)) _groupStartFuture = null;
    });
    _groupStartFuture = start;
    return start;
  }

  Future<void> _startGroupLifecycleInternal() async {
    final previousTeardown = _groupTeardownFuture;
    if (previousTeardown != null) await previousTeardown;
    if (!_groupIsConfigured || _disposed) return;
    final generation = _groupGeneration;
    final values = _authoritativeValues;
    if (values == null) return;
    final alertRuntimeController = widget.alertRuntimeController;
    if (alertRuntimeController != null) {
      await alertRuntimeController.start();
      await alertRuntimeController.settled;
    }
    final recoveryPlatform = widget.alertPlatform;
    if (recoveryPlatform != null) {
      try {
        await recoveryPlatform.prepareRideRecovery(
          rideId: values.rideId,
          memberId: values.memberId,
        );
      } on Object catch (error) {
        _debugLog('Active ride recovery identity could not be saved: $error');
      }
    }
    final controller = await _controllerReady.future;
    if (!await controller.permissionReady) {
      _setGroupError('Location permission is required for live ride alerts.');
      return;
    }
    unawaited(_requestNotificationPermission());
    if (!mounted || _disposed || generation != _groupGeneration) return;

    final sharedChannel = alertRuntimeController?.channel;
    final channel =
        sharedChannel ??
        widget.channelFactory?.call(
          rideId: values.rideId,
          memberId: values.memberId,
        ) ??
        (widget.supabaseClient == null
            ? null
            : SupabaseRealtimeRideChannel.fromSupabase(
                client: widget.supabaseClient!,
                rideId: values.rideId,
                memberId: values.memberId,
                publishPosition: (state) =>
                    widget.rideApi?.publishLocation(values.rideId, state) ??
                    Future<void>.error(
                      StateError(
                        'Authenticated location publisher unavailable.',
                      ),
                    ),
              ));
    final ownsChannel = sharedChannel == null;
    if (channel == null) {
      _setGroupError('Live rider updates are unavailable.');
      return;
    }
    final groupController =
        widget.groupControllerFactory?.call(
          myMemberId: values.memberId,
          members: values.members,
          snapshots: values.snapshots,
          remoteStates: channel.states,
          connectionStates: channel.connectionStates,
        ) ??
        GroupRideController(
          myMemberId: values.memberId,
          members: values.members,
          snapshots: values.snapshots,
          remoteStates: channel.states,
          connectionStates: channel.connectionStates,
        );
    final snapshots = widget.rideApi;
    final publisher =
        widget.publisherFactory?.call(
          rideId: values.rideId,
          memberId: values.memberId,
          channel: channel,
          snapshots: snapshots ?? _MissingSnapshotPublisher(),
        ) ??
        (snapshots == null
            ? null
            : LiveStatePublisher(
                rideId: values.rideId,
                memberId: values.memberId,
                channel: channel,
                snapshots: snapshots,
              ));
    if (publisher == null) {
      await groupController.dispose();
      if (ownsChannel) await channel.dispose();
      _setGroupError('Live rider updates are unavailable.');
      return;
    }

    if (generation != _groupGeneration || !_groupIsConfigured || _disposed) {
      await publisher.dispose();
      await groupController.dispose();
      if (ownsChannel) await channel.dispose();
      return;
    }

    final rideApi = widget.rideApi;
    final alertPlatform = widget.alertPlatform;
    final sharedCoordinator = alertRuntimeController?.coordinator;
    if (alertRuntimeController != null &&
        (sharedCoordinator == null ||
            sharedCoordinator.rideId != values.rideId ||
            sharedCoordinator.memberId != values.memberId)) {
      await publisher.dispose();
      await groupController.dispose();
      if (ownsChannel) await channel.dispose();
      _setGroupError('Live ride alerts are unavailable.');
      return;
    }
    _channel = channel;
    _ownsChannel = ownsChannel;
    _groupController = groupController;
    _publisher = publisher;
    final coordinator =
        sharedCoordinator ??
        (alertPlatform == null || rideApi == null
            ? null
            : RideAlertCoordinator(
                rideId: values.rideId,
                memberId: values.memberId,
                api: rideApi,
                platform: alertPlatform,
              ));
    _alertCoordinator = coordinator;
    _ownsAlertCoordinator = coordinator != null && sharedCoordinator == null;
    final autoController = _autoController;
    final autoProjection = coordinator == null || autoController == null
        ? null
        : AndroidAutoRideProjection(
            coordinator: coordinator,
            carSurface: GoogleMapsAndroidAutoCarSurface(autoController),
            markerMap: GoogleAutoGroupMarkerMap(autoController),
            myMemberId: values.memberId,
            render: _renderMarker,
            navigationAudioMuted: _navigationAudioMuted,
          );
    _autoProjection = autoProjection;
    if (autoProjection != null && _carAvailable) {
      unawaited(autoProjection.attach());
    }
    _rideEventSubscription = channel.events.listen((event) {
      _mergeRideEvents([event]);
      if (_ownsAlertCoordinator) {
        unawaited(coordinator?.mergeEvents([event]));
      }
    });
    _remoteStateSubscription = channel.states.listen((state) {
      if (_ownsAlertCoordinator) {
        unawaited(
          coordinator?.updateLocations([
            RideLocationSnapshot(
              rideId: values.rideId,
              memberId: state.memberId,
              latitude: state.latitude,
              longitude: state.longitude,
              recordedAt: state.recordedAt,
              speedMps: state.speedMps,
              headingDeg: state.headingDeg,
              accuracyM: state.accuracyM,
              routeProgressM: state.routeProgressM,
              navigationState: state.navigationState,
              routeVersion: state.routeVersion,
            ),
          ]),
        );
      }
    });
    _rideAcknowledgementSubscription = channel.acknowledgements.listen((
      acknowledgement,
    ) {
      if (_ownsAlertCoordinator) {
        unawaited(coordinator?.mergeAcknowledgement(acknowledgement));
      }
    });
    // A member joining/leaving isn't broadcast with full membership data (to
    // avoid duplicating membership logic client-side); refresh authoritative
    // state immediately instead of waiting for the periodic poll.
    _membershipChangeSubscription = channel.membershipChanges.listen((_) {
      unawaited(widget.sessionController?.refresh());
    });
    _alertStateSubscription = coordinator?.states.listen((_) {
      if (mounted && !_disposed) setState(() {});
    });
    _alertActionSubscription = alertRuntimeController != null
        ? alertRuntimeController.actions.listen(_handleAlertAction)
        : coordinator?.actions.listen(_handleAlertAction);
    _groupMessageSubscription = groupController.connectionMessage.listen(
      _setGroupError,
    );
    _publisherErrorSubscription = publisher.errors.listen((error) {
      _setGroupError('Live rider updates are unavailable.');
    });
    final initialSubscription = Completer<void>();
    _connectionSubscription = channel.connectionStates.listen((state) {
      if (_ownsAlertCoordinator) {
        unawaited(
          coordinator?.setOnline(
            state == RideChannelConnectionState.subscribed,
          ),
        );
      }
      if (state == RideChannelConnectionState.subscribed) {
        if (!initialSubscription.isCompleted) {
          initialSubscription.complete();
        } else if (_groupReady) {
          unawaited(_queueRecoveryAfterSubscribe(generation));
        }
      } else if (!initialSubscription.isCompleted &&
          (state == RideChannelConnectionState.error ||
              state == RideChannelConnectionState.disconnected)) {
        initialSubscription.completeError(
          StateError('The live rider channel did not subscribe.'),
        );
      }
    });
    try {
      await channel.connect();
      await initialSubscription.future.timeout(const Duration(seconds: 15));
      if (!mounted || _disposed || generation != _groupGeneration) return;
      await widget.sessionController?.refresh();
      if (!mounted || _disposed || !_groupIsConfigured) {
        await _stopGroupLifecycle();
        return;
      }
      _replaceAuthoritativeState();
      final navigationController = await _controllerReady.future;
      if (!await navigationController.permissionReady) {
        await _stopGroupLifecycle();
        return;
      }
      publisher.start(navigationController.progressSamples);
      _groupReady = true;
      _attachOverlayIfPossible();
      if (coordinator != null && _ownsAlertCoordinator) {
        unawaited(coordinator.mergeEvents(_eventsById.values));
        unawaited(coordinator.onSubscribed());
      }
    } on Object catch (error) {
      _setGroupError('Live rider updates are unavailable.');
      _debugLog('Live rider channel failed: $error');
      await _stopGroupLifecycle();
    }
  }

  Future<void> _requestNotificationPermission() async {
    try {
      var status = await Permission.notification.status;
      if (status.isDenied) status = await Permission.notification.request();
      if (!status.isGranted) {
        _setGroupError(
          'Allow notifications to use SOS actions while RideGether is in the background.',
        );
      }
    } on MissingPluginException catch (error) {
      _debugLog('Notification permission check unavailable: $error');
    }
  }

  void _replaceAuthoritativeState() {
    final values = _authoritativeValues;
    final groupController = _groupController;
    if (values == null || groupController == null) return;
    groupController.replaceAuthoritativeState(
      members: values.members,
      snapshots: values.snapshots,
    );
    final names = {
      for (final member in values.members) member.id: member.displayName,
    };
    _mergeRideEvents(values.events);
    final coordinator = _alertCoordinator;
    if (coordinator != null) {
      unawaited(() async {
        await coordinator.updateMemberNames(names);
        await coordinator.updateLocations(values.snapshots);
        await coordinator.mergeAuthoritativeEvents(values.events);
      }());
    }
    unawaited(_autoProjection?.updateMemberNames(names));
  }

  void _mergeRideEvents(Iterable<RideEvent> events, {bool notify = true}) {
    if (_disposed) return;
    var changed = false;
    var receivedSos = false;
    var receivedMessage = false;
    RideEvent? newestReceivedMessage;
    for (final event in events) {
      final previous = _eventsById[event.id];
      if (previous == null || event.updatedAt.isAfter(previous.updatedAt)) {
        _eventsById[event.id] = event;
        changed = true;
        if (previous == null && event.memberId != widget.currentMemberId) {
          receivedSos = receivedSos || (event.isSos && event.isOpen);
          receivedMessage = receivedMessage || event.isGroupMessage;
          if (event.isGroupMessage &&
              (newestReceivedMessage == null ||
                  event.createdAt.isAfter(newestReceivedMessage.createdAt))) {
            newestReceivedMessage = event;
          }
        }
      }
    }
    if (!changed) return;
    if (!_disposed) {
      _chatMessages.value =
          _eventsById.values
              .where((event) => event.isGroupMessage)
              .toList(growable: false)
            ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }
    // The native ride alert service owns audio once a coordinator is active.
    if (_alertCoordinator == null) {
      if (notify && receivedSos) {
        unawaited(HapticFeedback.vibrate());
        unawaited(SystemSound.play(SystemSoundType.alert));
      } else if (notify && receivedMessage) {
        unawaited(HapticFeedback.mediumImpact());
      }
    }
    if (notify && newestReceivedMessage != null) {
      _showTransientMessage(newestReceivedMessage);
    }
    _applyDecoratedMarkers();
    if (notify && mounted && !_disposed) setState(() {});
  }

  void _showTransientMessage(RideEvent event) {
    _messageBannerTimer?.cancel();
    _visibleMessageId = event.id;
    _messageBannerTimer = Timer(_messageBannerDuration, () {
      if (_disposed || !mounted || _visibleMessageId != event.id) return;
      setState(() => _visibleMessageId = null);
    });
  }

  void _dismissTransientMessage() {
    _messageBannerTimer?.cancel();
    _messageBannerTimer = null;
    setState(() => _visibleMessageId = null);
  }

  Set<String> get _openSosMemberIds => _eventsById.values
      .where((event) => event.isSos && event.isOpen)
      .map((event) => event.memberId)
      .toSet();

  List<RideEvent> get _openSosEvents =>
      _eventsById.values.where((event) => event.isSos && event.isOpen).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  void _applyDecoratedMarkers() {
    if (_lastMarkerStates.isEmpty) return;
    final overlay = _overlay;
    final sosMembers = _openSosMemberIds;
    final decorated = _lastMarkerStates
        .map(
          (state) => state.copyWith(isSos: sosMembers.contains(state.memberId)),
        )
        .toList();
    if (overlay != null) {
      unawaited(
        overlay
            .apply(decorated)
            .then(
              (_) {
                if (identical(_overlay, overlay) &&
                    _groupError == 'Live rider markers are unavailable.') {
                  _setGroupError(null);
                }
              },
              onError: (Object error, StackTrace stackTrace) {
                if (!identical(_overlay, overlay)) return;
                _debugLog('Live rider marker update failed: $error');
                _setGroupError('Live rider markers are unavailable.');
              },
            ),
      );
    }
    unawaited(_autoProjection?.updateMarkers(decorated));
  }

  Future<void> _queueRecoveryAfterSubscribe(int generation) {
    final previous = _recoveryTail ?? Future<void>.value();
    late final Future<void> recovery;
    recovery = _runRecoveryAfter(previous, generation).whenComplete(() {
      if (identical(_recoveryTail, recovery)) _recoveryTail = null;
    });
    _recoveryTail = recovery;
    return recovery;
  }

  Future<void> _runRecoveryAfter(Future<void> previous, int generation) async {
    try {
      await previous;
    } catch (error) {
      _debugLog('Previous live rider recovery failed: $error');
    }
    if (_disposed || generation != _groupGeneration || !_groupIsConfigured) {
      return;
    }
    try {
      await _recoverAfterSubscribe(generation);
    } catch (error) {
      _setGroupError('Live rider updates are unavailable.');
      _debugLog('Live rider recovery failed: $error');
    }
  }

  Future<void> _recoverAfterSubscribe(int generation) async {
    final publisher = _publisher;
    if (publisher == null || !_groupReady || _disposed || !_groupIsConfigured) {
      return;
    }
    publisher.pause();
    try {
      await widget.sessionController?.refresh();
      if (generation != _groupGeneration) return;
      if (!mounted || _disposed || !_groupIsConfigured) {
        await _stopGroupLifecycle();
        return;
      }
      _replaceAuthoritativeState();
      unawaited(_alertCoordinator?.onSubscribed());
    } catch (error) {
      _setGroupError('Live rider updates are unavailable.');
      _debugLog('Live rider state refresh failed: $error');
    } finally {
      if (!_disposed &&
          generation == _groupGeneration &&
          _groupReady &&
          _groupIsConfigured) {
        publisher.resume();
      }
    }
  }

  void _onViewCreated(GoogleNavigationViewController controller) {
    if (_disposed) return;
    if (_mapController?.getViewId() != controller.getViewId()) {
      final previousOverlay = _overlay;
      _overlay = null;
      if (previousOverlay != null) {
        unawaited(
          previousOverlay.clear().catchError((Object error) {
            _debugLog('Previous live rider overlay clear failed: $error');
          }),
        );
      }
    }
    _mapController = controller;
    _attachOverlayIfPossible();
  }

  void _attachOverlayIfPossible() {
    final mapController = _mapController;
    final groupController = _groupController;
    final memberId = _authoritativeValues?.memberId;
    if (mapController == null || groupController == null || memberId == null) {
      return;
    }
    if (_overlay != null) return;
    final overlay =
        widget.overlayFactory?.call(
          map: GoogleNavigationGroupMarkerMap(mapController),
          myMemberId: memberId,
          render: _renderMarker,
        ) ??
        GoogleGroupOverlayController(
          map: GoogleNavigationGroupMarkerMap(mapController),
          myMemberId: memberId,
          render: _renderMarker,
        );
    _overlay = overlay;
    _markerSubscription ??= groupController.markers.listen((states) {
      _lastMarkerStates = states;
      _applyDecoratedMarkers();
    });
    _applyDecoratedMarkers();
  }

  Future<ByteData> _renderMarker(RiderMarkerState state) async {
    final bytes = widget.avatarRepository == null || state.avatarPath == null
        ? null
        : await widget.avatarRepository!.load(state.avatarPath!);
    return RiderMarkerRenderer().render(state, bytes);
  }

  void _setGroupError(String? message) {
    if (!mounted || _disposed) return;
    if (_groupError == message) return;
    setState(() => _groupError = message);
  }

  Future<void> _showJoinCode() async {
    final code = widget.joinCode?.trim();
    if (code == null || code.isEmpty || !mounted) return;
    final link = RideJoinLink.shareUrl(code);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => ResponsiveDialogWidth(
        child: AlertDialog(
          title: const Text('Join code'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 220,
                child: QrImageView(
                  data: link,
                  version: QrVersions.auto,
                  backgroundColor: Colors.white,
                  padding: const EdgeInsets.all(32),
                  semanticsLabel: 'QR code to join this ride',
                ),
              ),
              const SizedBox(height: 8),
              SelectableText(
                code,
                textAlign: TextAlign.center,
                style: Theme.of(dialogContext).textTheme.headlineMedium,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: code));
                if (!dialogContext.mounted) return;
                Navigator.pop(dialogContext);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Join code copied')),
                  );
                }
              },
              child: const Text('Copy'),
            ),
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: link));
                if (!dialogContext.mounted) return;
                Navigator.pop(dialogContext);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Ride link copied')),
                  );
                }
              },
              child: const Text('Copy link'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  String _newEventId() {
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  String _memberName(String memberId) =>
      widget.members
          .where((member) => member.id == memberId)
          .map((member) => member.displayName)
          .firstOrNull ??
      'Rider';

  bool get _isLeader => widget.members.any(
    (member) => member.id == widget.currentMemberId && member.isLeader,
  );

  Future<void> _showSosHold() async {
    if (_eventActionPending ||
        widget.rideApi == null ||
        widget.rideId == null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _SosHoldDialog(),
    );
    if (confirmed != true || !mounted) return;
    await _sendSos();
  }

  /// Shared by the phone's hold-to-confirm dialog and the car's own two-step
  /// confirmation, which never re-confirms on the phone.
  Future<void> _sendSos() => _runEventAction(() async {
    final progress = _latestProgressSample;
    final event = await widget.rideApi!.createSos(
      rideId: widget.rideId!,
      eventId: _newEventId(),
      latitude: progress?.location.latitude,
      longitude: progress?.location.longitude,
      accuracyM: progress?.location.accuracyM,
      routeProgressM: progress?.routeProgressM,
      routeVersion: progress?.routeVersion,
    );
    _mergeRideEvents([event]);
    unawaited(_alertCoordinator?.mergeEvents([event]));
    await widget.sessionController?.refresh();
    if (mounted) {
      HapticFeedback.heavyImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('SOS sent to your ride group.')),
      );
    }
  });

  Future<void> _showRideChat() async {
    if (_eventActionPending ||
        widget.rideApi == null ||
        widget.rideId == null) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _RideChatSheet(
        messages: _chatMessages,
        currentMemberId: widget.currentMemberId,
        memberNames: {
          for (final member in widget.members) member.id: member.displayName,
        },
        onSend: _sendMessage,
      ),
    );
  }

  /// Shared by the phone composer sheet and car-originated preset/voice actions.
  Future<void> _sendMessage({String? presetCode, String? text}) =>
      _runEventAction(() async {
        final event = await widget.rideApi!.createMessage(
          rideId: widget.rideId!,
          eventId: _newEventId(),
          presetCode: presetCode,
          text: text,
        );
        _mergeRideEvents([event]);
        unawaited(_alertCoordinator?.mergeEvents([event]));
        await widget.sessionController?.refresh();
        if (mounted) {
          HapticFeedback.mediumImpact();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Message sent to the group.')),
          );
        }
      });

  Future<void> _acknowledgeSos(RideEvent event) async {
    final coordinator = _alertCoordinator;
    try {
      if (coordinator != null) {
        await coordinator.acknowledge(event.id);
      } else {
        await _runEventAction(() async {
          final result = await widget.rideApi!.acknowledgeEvent(
            widget.rideId!,
            event.id,
          );
          _mergeRideEvents([result.event]);
          await widget.sessionController?.refresh();
        });
      }
    } on Object catch (error) {
      _debugLog('SOS acknowledgement persistence failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not save acknowledgement. SOS audio is still active.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _resolveSos(RideEvent event) => _runEventAction(() async {
    final updated = await widget.rideApi!.resolveEvent(
      widget.rideId!,
      event.id,
    );
    _mergeRideEvents([updated]);
    unawaited(_alertCoordinator?.mergeEvents([updated]));
    await widget.sessionController?.refresh();
  });

  Future<void> _viewSosRider(RideEvent event) async {
    await _alertCoordinator?.openAlert(event.id);
    final marker = _lastMarkerStates
        .where((state) => state.memberId == event.memberId)
        .firstOrNull;
    final latitude = event.latitude ?? marker?.latitude;
    final longitude = event.longitude ?? marker?.longitude;
    if (latitude == null || longitude == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This rider’s location is unavailable.'),
          ),
        );
      }
      return;
    }
    unawaited(_autoProjection?.focusRider(latitude, longitude));
    final map = _mapController;
    if (map == null) return;
    try {
      await map.animateCamera(
        CameraUpdate.newLatLngZoom(
          LatLng(latitude: latitude, longitude: longitude),
          16,
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not center the map on this rider.'),
          ),
        );
      }
    }
  }

  /// Native "show rider" notification taps arrive here while the app is
  /// foregrounded, as do all Android Auto action-strip/preset/voice actions.
  void _handleAlertAction(RideAlertAction action) {
    if (action is ShowSosRider) {
      final event = _eventsById[action.eventId];
      if (event != null) unawaited(_viewSosRider(event));
    } else if (action is RequestSos) {
      if (!_eventActionPending &&
          widget.rideApi != null &&
          widget.rideId != null) {
        unawaited(_sendSos());
      }
    } else if (action is SelectMessagePreset) {
      unawaited(_sendMessage(presetCode: action.presetCode));
    } else if (action is SubmitVoiceText) {
      final text = action.text.trim();
      if (text.isNotEmpty && text.length <= _customMessageMaxLength) {
        unawaited(_sendMessage(text: text));
      }
    } else if (action is SetNavigationAudioMuted) {
      unawaited(_setNavigationAudioMuted(action.muted));
    } else if (action is EndNavigation) {
      unawaited(_controller?.stopGuidance());
    }
  }

  Future<void> _runEventAction(Future<void> Function() action) async {
    if (_eventActionPending) return;
    setState(() => _eventActionPending = true);
    try {
      await action();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not send the group update. Please try again.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _eventActionPending = false);
    }
  }

  Future<void> _toggleNavigationAudio() async {
    final muted = !_requestedNavigationAudioMuted;
    await _setNavigationAudioMuted(muted);
  }

  Future<void> _setNavigationAudioMuted(bool muted) async {
    final controller = _controller;
    if (controller == null) return;
    final request = ++_navigationAudioRequest;
    _requestedNavigationAudioMuted = muted;
    try {
      await controller.setAudioMuted(muted);
      if (!mounted || !identical(_controller, controller)) return;
      setState(() => _navigationAudioMuted = muted);
      await _autoProjection?.updateNavigationAudioMuted(muted);
    } catch (error) {
      _debugLog('Navigation audio update failed: $error');
      if (mounted && identical(_controller, controller)) {
        if (request == _navigationAudioRequest) {
          _requestedNavigationAudioMuted = _navigationAudioMuted;
          unawaited(
            _autoProjection?.updateNavigationAudioMuted(_navigationAudioMuted),
          );
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update navigation audio.')),
        );
      }
    }
  }

  Future<void> _handleGpsHealth(NavigationGpsHealth health) async {
    if (_disposed || !mounted) return;
    setState(() {
      _gpsHealth = health;
      if (health != NavigationGpsHealth.lost) _locationServiceOff = false;
    });
    if (health != NavigationGpsHealth.lost) return;

    bool enabled;
    try {
      enabled =
          await (widget.locationServiceEnabledCheck ??
              Geolocator.isLocationServiceEnabled)();
    } catch (error) {
      _debugLog('Location service status check failed: $error');
      return;
    }
    if (_disposed || !mounted || _gpsHealth != NavigationGpsHealth.lost) {
      return;
    }
    setState(() => _locationServiceOff = !enabled);
  }

  Future<void> _openLocationSettings() async {
    await (widget.openLocationSettings ?? Geolocator.openLocationSettings)();
  }

  RideEvent? get _visibleMessage {
    final id = _visibleMessageId;
    if (id == null) return null;
    final event = _eventsById[id];
    return event?.isGroupMessage ?? false ? event : null;
  }

  Widget _buildSosBanner(RideEvent event) {
    final alert = _alertCoordinator?.state.sos[event.id];
    final ownSos = event.memberId == widget.currentMemberId;
    final hasLocation = alert != null
        ? alert.location != null
        : (event.latitude != null ||
              _lastMarkerStates.any(
                (state) => state.memberId == event.memberId,
              ));
    final acknowledged =
        alert?.acknowledged ?? (event.status == RideEventStatus.acknowledged);
    final pendingSync = alert?.pendingSync ?? false;
    final canAcknowledge = !ownSos && event.isOpen && !acknowledged;
    final canResolve = ownSos || _isLeader;
    return Container(
      key: const Key('activeSosBanner'),
      decoration: BoxDecoration(
        gradient: RideGetherColors.dangerGradient,
        borderRadius: BorderRadius.circular(RideGetherRadii.card),
        boxShadow: [
          BoxShadow(
            color: RideGetherColors.dangerGradientEnd.withValues(alpha: 0.45),
            blurRadius: 20,
            spreadRadius: 1,
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.sos, color: Colors.white),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      ownSos
                          ? 'Your SOS is active'
                          : 'SOS from ${_memberName(event.memberId)}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text(
                    acknowledged ? 'Acknowledged' : 'Needs help',
                    style: const TextStyle(color: Colors.white),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                alert != null
                    ? alert.locationLabel
                    : (hasLocation
                          ? 'Rider location available'
                          : 'Location unavailable'),
                style: const TextStyle(color: Colors.white),
              ),
              if (alert != null && !ownSos) ...[
                const SizedBox(height: 4),
                Text(
                  _formatSosRoute(alert),
                  style: const TextStyle(color: Colors.white),
                ),
              ],
              if (pendingSync) ...[
                const SizedBox(height: 4),
                const Text(
                  'Acknowledged — waiting to sync',
                  style: TextStyle(
                    color: Colors.white,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
              if (alert?.syncError != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Acknowledgement could not sync: ${alert!.syncError}',
                  style: const TextStyle(color: Colors.white),
                ),
              ],
              if (canAcknowledge || canResolve || !ownSos)
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    if (!ownSos)
                      TextButton.icon(
                        key: const Key('viewSosRiderButton'),
                        onPressed: () => _viewSosRider(event),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.location_searching),
                        label: const Text('View rider'),
                      ),
                    if (canAcknowledge)
                      TextButton(
                        key: const Key('acknowledgeSosButton'),
                        onPressed: _eventActionPending
                            ? null
                            : () => _acknowledgeSos(event),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                        child: const Text('Acknowledge'),
                      ),
                    if (canResolve)
                      BrandDangerButton(
                        key: const Key('resolveSosButton'),
                        label: ownSos ? 'Resolve SOS' : 'Resolve',
                        onPressed: _eventActionPending
                            ? null
                            : () => _resolveSos(event),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessageBanner(RideEvent event) => Material(
    key: const Key('groupMessageBanner'),
    color: RideGetherColors.bgRaised,
    elevation: 3,
    borderRadius: BorderRadius.circular(RideGetherRadii.card),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(
            event.isBreakMessage ? Icons.coffee : Icons.chat_bubble,
            color: event.isBreakMessage ? RideGetherColors.accentSolid : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${_memberName(event.memberId)}: ${rideEventDisplayText(event)}',
            ),
          ),
          IconButton(
            tooltip: 'Dismiss message',
            onPressed: _dismissTransientMessage,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    ),
  );

  @override
  void didUpdateWidget(covariant LiveNavigationScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route.version != widget.route.version) {
      unawaited(_replaceNavigationRoute(widget.route));
    } else {
      final before = oldWidget.routeProgress;
      final after = widget.routeProgress;
      if (before != null &&
          after != null &&
          before.routeVersion == after.routeVersion &&
          after.nextStopIndex == before.nextStopIndex + 1) {
        unawaited(_continueAfterGroupStop());
      }
    }
    if (oldWidget.events != widget.events) {
      _mergeRideEvents(widget.events);
      if (_ownsAlertCoordinator) {
        unawaited(_alertCoordinator?.mergeAuthoritativeEvents(widget.events));
      }
    }
    if (!_groupIsConfigured) {
      unawaited(
        _stopGroupLifecycle(terminal: widget.terminalRideExitRequested),
      );
      return;
    }
    if (oldWidget.members != widget.members ||
        oldWidget.snapshots != widget.snapshots ||
        oldWidget.currentMemberId != widget.currentMemberId ||
        oldWidget.sessionController != widget.sessionController) {
      _replaceAuthoritativeState();
    }
    if (_groupController == null) {
      unawaited(_startGroupLifecycle());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _messageBannerTimer?.cancel();
    _messageBannerTimer = null;
    _chatMessages.dispose();
    if (widget.terminalRideExitRequested) _terminalTeardownRequested = true;
    _publisher?.pause();
    unawaited(_stopGroupLifecycle(terminal: _terminalTeardownRequested));
    unawaited(_disposeResources());
    super.dispose();
  }

  Future<void> _disposeResources() {
    final pending = _teardownFuture;
    if (pending != null) return pending;
    late final Future<void> teardown;
    teardown = _disposeResourcesInternal().whenComplete(() {
      if (identical(_teardownFuture, teardown)) _teardownFuture = null;
    });
    _teardownFuture = teardown;
    return teardown;
  }

  Future<void> _disposeResourcesInternal() async {
    await _authSubscription?.cancel();
    _authSubscription = null;
    // Stop emitting and collecting locations before any potentially slow
    // realtime teardown. This keeps ride exit from extending GPS use.
    _publisher?.pause();
    await _publisher?.stop();
    await _subscription?.cancel();
    await _progressSubscription?.cancel();
    await _gpsHealthSubscription?.cancel();
    await _waypointArrivalSubscription?.cancel();
    try {
      await _controller?.dispose();
    } catch (error) {
      _debugLog('Navigation controller dispose failed: $error');
    }
    _controller = null;
    await _stopGroupLifecycle(terminal: _terminalTeardownRequested);
  }

  Future<void> _stopGroupLifecycle({bool terminal = false}) {
    _terminalTeardownRequested = _terminalTeardownRequested || terminal;
    _groupGeneration++;
    _groupReady = false;
    _groupStartFuture = null;
    _recoveryTail = null;
    final pending = _groupTeardownFuture;
    if (pending != null) return pending;
    final publisher = _publisher;
    final channel = _channel;
    final ownsChannel = _ownsChannel;
    final groupController = _groupController;
    final overlay = _overlay;
    final publisherErrors = _publisherErrorSubscription;
    final connections = _connectionSubscription;
    final groupMessages = _groupMessageSubscription;
    final markers = _markerSubscription;
    final rideEvents = _rideEventSubscription;
    final rideAcknowledgements = _rideAcknowledgementSubscription;
    final membershipChanges = _membershipChangeSubscription;
    final remoteStates = _remoteStateSubscription;
    final alertCoordinator = _alertCoordinator;
    final ownsAlertCoordinator = _ownsAlertCoordinator;
    final alertStates = _alertStateSubscription;
    final alertActions = _alertActionSubscription;
    final autoProjection = _autoProjection;
    groupController?.stopRefreshTimer();
    _publisher = null;
    _channel = null;
    _ownsChannel = false;
    _groupController = null;
    _overlay = null;
    _publisherErrorSubscription = null;
    _connectionSubscription = null;
    _groupMessageSubscription = null;
    _markerSubscription = null;
    _rideEventSubscription = null;
    _rideAcknowledgementSubscription = null;
    _membershipChangeSubscription = null;
    _remoteStateSubscription = null;
    _alertCoordinator = null;
    _ownsAlertCoordinator = false;
    _alertStateSubscription = null;
    _alertActionSubscription = null;
    _autoProjection = null;
    _lastMarkerStates = const [];
    late final Future<void> teardown;
    teardown =
        () async {
          await publisherErrors?.cancel();
          try {
            await publisher?.dispose();
          } catch (error) {
            _debugLog('Live rider publisher dispose failed: $error');
          }
          try {
            if (ownsChannel) await channel?.dispose();
          } catch (error) {
            _debugLog('Live rider channel dispose failed: $error');
          }
          try {
            await groupController?.dispose();
          } catch (error) {
            _debugLog('Live rider controller dispose failed: $error');
          }
          unawaited(connections?.cancel());
          unawaited(groupMessages?.cancel());
          unawaited(markers?.cancel());
          unawaited(rideEvents?.cancel());
          unawaited(rideAcknowledgements?.cancel());
          unawaited(membershipChanges?.cancel());
          unawaited(remoteStates?.cancel());
          unawaited(alertStates?.cancel());
          unawaited(alertActions?.cancel());
          if (autoProjection != null) {
            try {
              await autoProjection.dispose();
            } catch (error) {
              _debugLog('Android Auto projection teardown failed: $error');
            }
          }
          if (alertCoordinator != null && ownsAlertCoordinator) {
            try {
              // Explicit leave/end clears durable recovery; any other teardown preserves it.
              if (_terminalTeardownRequested) {
                await alertCoordinator.endRide();
              } else {
                await alertCoordinator.dispose();
              }
            } catch (error) {
              _debugLog('Ride alert coordinator teardown failed: $error');
            }
          } else if (_terminalTeardownRequested) {
            try {
              await widget.alertPlatform?.endRide();
            } catch (error) {
              _debugLog('Ride recovery cleanup failed: $error');
            }
          }
          try {
            await overlay?.clear();
          } catch (error) {
            _debugLog('Live rider overlay clear failed: $error');
          }
          final clearAvatarSessionCache = widget.avatarSessionCacheClearer;
          if (clearAvatarSessionCache != null) {
            clearAvatarSessionCache();
          } else {
            widget.avatarRepository?.clearSessionCache();
          }
        }().whenComplete(() {
          if (identical(_groupTeardownFuture, teardown)) {
            _groupTeardownFuture = null;
            _terminalTeardownRequested = false;
          }
        });
    _groupTeardownFuture = teardown;
    return teardown;
  }

  String? get _message =>
      _error ??
      switch (_status) {
        NavigationStatus.idle || NavigationStatus.requestingPermission =>
          'Allow location access to navigate.',
        NavigationStatus.permissionCancelled =>
          'Background location is needed to continue navigation.',
        NavigationStatus.permissionDenied =>
          'Location permission is needed for navigation.',
        NavigationStatus.permissionPermanentlyDenied =>
          'Enable location permission in app settings, then retry.',
        NavigationStatus.initializing => 'Starting navigation?',
        NavigationStatus.waitingForLocation => 'Waiting for your location?',
        NavigationStatus.routeLoading => 'Loading your group route?',
        NavigationStatus.offRoute ||
        NavigationStatus.rejoining => 'Off route, rejoining',
        NavigationStatus.arrived => 'You have arrived.',
        NavigationStatus.guidanceStopped =>
          'Navigation ended. Ride sharing remains active.',
        NavigationStatus.error =>
          'Navigation could not continue. Please retry.',
        NavigationStatus.onRoute => null,
      };

  Widget _buildGpsHealthBanner() {
    final lost = _gpsHealth == NavigationGpsHealth.lost;
    return Material(
      key: const Key('gpsHealthBanner'),
      color: lost
          ? Theme.of(context).colorScheme.errorContainer
          : Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(lost ? Icons.gps_off : Icons.gps_not_fixed, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                lost
                    ? 'GPS signal lost. Navigation will resume when the signal returns.'
                    : 'Searching for GPS…',
              ),
            ),
            if (lost && _locationServiceOff)
              TextButton(
                key: const Key('openLocationSettingsButton'),
                onPressed: _openLocationSettings,
                child: const Text('Open location settings'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final needsRetry =
        _error != null ||
        {
          NavigationStatus.permissionDenied,
          NavigationStatus.permissionPermanentlyDenied,
          NavigationStatus.permissionCancelled,
          NavigationStatus.error,
        }.contains(_status);
    final showMap = {
      NavigationStatus.waitingForLocation,
      NavigationStatus.routeLoading,
      NavigationStatus.onRoute,
      NavigationStatus.offRoute,
      NavigationStatus.rejoining,
      NavigationStatus.arrived,
    }.contains(_status);
    final openSos = _openSosEvents.firstOrNull;
    final visibleMessage = _visibleMessage;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  if (showMap)
                    widget.navigationHostBuilder?.call(
                          widget.mapId,
                          _onViewCreated,
                        ) ??
                        GoogleNavigationHost(
                          mapId: widget.mapId,
                          onViewCreated: _onViewCreated,
                        )
                  else
                    const Center(child: Icon(Icons.navigation, size: 64)),
                  if (_gpsHealth != NavigationGpsHealth.available ||
                      openSos != null ||
                      visibleMessage != null)
                    Positioned(
                      top: 12,
                      left: 12,
                      right: 12,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_gpsHealth != NavigationGpsHealth.available)
                            _buildGpsHealthBanner(),
                          if (_gpsHealth != NavigationGpsHealth.available &&
                              (openSos != null || visibleMessage != null))
                            const SizedBox(height: 8),
                          if (openSos != null)
                            _buildSosBanner(openSos)
                          else if (visibleMessage != null)
                            _buildMessageBanner(visibleMessage),
                        ],
                      ),
                    ),
                  if (_message != null)
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
                          maxWidth: 760,
                        ),
                        child: Card(
                          margin: const EdgeInsets.all(12),
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(_message!, textAlign: TextAlign.center),
                                if (kDebugMode && _diagnostics != null) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    'Navigation diagnostics',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                  const SizedBox(height: 8),
                                  SelectableText(
                                    _diagnostics!.displayText,
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                                if (_status ==
                                    NavigationStatus
                                        .permissionPermanentlyDenied)
                                  TextButton(
                                    onPressed: openAppSettings,
                                    child: const Text('Open settings'),
                                  ),
                                if (needsRetry)
                                  TextButton(
                                    onPressed: _start,
                                    child: Text(
                                      _errorCode ==
                                              NavigationErrorCode
                                                  .termsNotAccepted
                                          ? 'Review navigation terms'
                                          : 'Retry',
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_groupError != null)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 12,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Material(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.94),
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            child: Text(
                              _groupError!,
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.end,
                spacing: 4,
                runSpacing: 4,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text('Riders: ${widget.riderCount}'),
                  ),
                  BrandDangerButton(
                    key: const Key('sosButton'),
                    label: 'SOS',
                    icon: Icons.sos,
                    onPressed: _eventActionPending || widget.rideApi == null
                        ? null
                        : _showSosHold,
                  ),
                  OutlinedButton.icon(
                    key: const Key('messageButton'),
                    onPressed: _eventActionPending || widget.rideApi == null
                        ? null
                        : _showRideChat,
                    icon: const Icon(Icons.chat_bubble_outline),
                    label: const Text('Message'),
                  ),
                  if (widget.joinCode?.trim().isNotEmpty ?? false)
                    TextButton.icon(
                      key: const Key('showJoinCodeButton'),
                      onPressed: _showJoinCode,
                      icon: const Icon(Icons.key),
                      label: const Text('Code'),
                    ),
                  BrandIconChip(
                    key: const Key('navigationAudioButton'),
                    semanticLabel: _navigationAudioMuted
                        ? 'Unmute navigation'
                        : 'Mute navigation',
                    isActive: _navigationAudioMuted,
                    onPressed: showMap ? _toggleNavigationAudio : null,
                    icon: Icons.volume_up,
                    activeIcon: Icons.volume_off,
                  ),
                  if (widget.rideActions != null) widget.rideActions!,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MissingSnapshotPublisher implements LiveStateSnapshotPublisher {
  @override
  Future<void> publishLocation(String rideId, LiveRiderState state) =>
      Future<void>.error(StateError('Ride API is not configured.'));
}

class _SosHoldDialog extends StatefulWidget {
  const _SosHoldDialog();

  @override
  State<_SosHoldDialog> createState() => _SosHoldDialogState();
}

class _SosHoldDialogState extends State<_SosHoldDialog> {
  static const _holdDuration = Duration(seconds: 2);
  Timer? _timer;
  Duration _elapsed = Duration.zero;
  double _progress = 0;

  void _startHold() {
    if (_timer != null) return;
    _elapsed = Duration.zero;
    HapticFeedback.selectionClick();
    _timer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (!mounted) return;
      _elapsed += const Duration(milliseconds: 40);
      if (_elapsed >= _holdDuration) {
        _timer?.cancel();
        _timer = null;
        HapticFeedback.heavyImpact();
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        _progress = _elapsed.inMilliseconds / _holdDuration.inMilliseconds;
      });
    });
  }

  void _cancelHold() {
    _timer?.cancel();
    _timer = null;
    _elapsed = Duration.zero;
    if (mounted) setState(() => _progress = 0);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ResponsiveDialogWidth(
    child: AlertDialog(
      title: const Text('Send SOS to the group?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'This alerts your active ride group. It does not call emergency services.',
          ),
          const SizedBox(height: 20),
          Semantics(
            button: true,
            label: 'Hold for two seconds to send SOS',
            child: Listener(
              onPointerDown: (_) => _startHold(),
              onPointerUp: (_) => _cancelHold(),
              onPointerCancel: (_) => _cancelHold(),
              child: Container(
                key: const Key('holdSosButton'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 18),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.error,
                  borderRadius: BorderRadius.circular(RideGetherRadii.button),
                ),
                child: Text(
                  _progress == 0 ? 'Hold to send SOS' : 'Keep holding…',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onError,
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: _progress,
            color: RideGetherColors.dangerSolid,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}

typedef _RideChatSender = Future<void> Function({
  String? presetCode,
  String? text,
});

class _RideChatSheet extends StatefulWidget {
  const _RideChatSheet({
    required this.messages,
    required this.currentMemberId,
    required this.memberNames,
    required this.onSend,
  });

  final ValueListenable<List<RideEvent>> messages;
  final String? currentMemberId;
  final Map<String, String> memberNames;
  final _RideChatSender onSend;

  @override
  State<_RideChatSheet> createState() => _RideChatSheetState();
}

class _RideChatSheetState extends State<_RideChatSheet> {
  final _controller = TextEditingController();
  bool _sending = false;

  Future<void> _send({String? presetCode, String? text}) async {
    if (_sending) return;
    setState(() => _sending = true);
    try {
      await widget.onSend(presetCode: presetCode, text: text);
      if (text != null) _controller.clear();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: 0.9,
    child: ResponsiveDialogWidth(
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            16 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Ride chat',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close chat',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const Text(
                    'Only type while stopped, or let a passenger use the phone.',
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    key: const Key('rideChatSheet'),
                    height: (constraints.maxHeight * 0.35).clamp(72.0, 360.0),
                    child: ValueListenableBuilder<List<RideEvent>>(
                      valueListenable: widget.messages,
                      builder: (context, messages, _) {
                        if (messages.isEmpty) {
                          return const Center(child: Text('No messages yet.'));
                        }
                        return ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: messages.length,
                          itemBuilder: (context, index) {
                            final event = messages[index];
                            final mine =
                                event.memberId == widget.currentMemberId;
                            final sender = mine
                                ? 'You'
                                : (event.senderName?.trim().isNotEmpty ?? false)
                                ? event.senderName!.trim()
                                : widget.memberNames[event.memberId] ?? 'Rider';
                            final time = TimeOfDay.fromDateTime(
                              event.createdAt.toLocal(),
                            ).format(context);
                            return Align(
                              alignment: mine
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Container(
                                key: Key('rideChatMessage_${event.id}'),
                                constraints: const BoxConstraints(
                                  maxWidth: 360,
                                ),
                                margin: const EdgeInsets.symmetric(vertical: 4),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: mine
                                      ? Theme.of(context)
                                            .colorScheme
                                            .primaryContainer
                                      : Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      sender,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(rideEventDisplayText(event)),
                                    const SizedBox(height: 2),
                                    Text(
                                      time,
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                  SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: rideMessagePresets.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final preset = rideMessagePresets[index];
                        return ActionChip(
                          key: Key('messagePreset_${preset.code}'),
                          avatar: preset.isBreak
                              ? const Icon(Icons.coffee, size: 18)
                              : null,
                          label: Text(preset.label),
                          onPressed: _sending
                              ? null
                              : () => _send(presetCode: preset.code),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('customMessageField'),
                    controller: _controller,
                    maxLength: _customMessageMaxLength,
                    maxLines: 3,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Custom message',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  BrandGradientButton(
                    key: const Key('sendCustomMessageButton'),
                    label: 'Send',
                    icon: Icons.send,
                    onPressed: _sending || _controller.text.trim().isEmpty
                        ? null
                        : () => _send(text: _controller.text.trim()),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Below 10 km shows one decimal place; at or above shows whole kilometres.
String _formatSosRoute(SosAlertPresentation alert) {
  final summary = alert.routeSummary;
  if (summary == null) return alert.routeLabel;
  final km = summary.distanceM / 1000;
  final distance = km >= 10
      ? '${km.round()} km'
      : '${km.toStringAsFixed(1)} km';
  final minutes = (summary.durationS / 60).round();
  final age = alert.routeAge;
  return age == null
      ? '$distance, $minutes min'
      : '$distance, $minutes min (${_formatAlertAge(age)} old)';
}

String _formatAlertAge(Duration age) {
  if (age.inMinutes < 1) return '${age.inSeconds}s';
  if (age.inHours < 1) return '${age.inMinutes}m';
  return '${age.inHours}h';
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
