import 'package:permission_handler/permission_handler.dart';

import '../../navigation/application/location_permission_service.dart';
import '../domain/car_runtime_contract.dart';

enum CarPhoneSetupOperation {
  createRide,
  joinRide,
  startRide,
  navigation,
  locationSharing,
}

final class CarPhoneSetupReadiness {
  const CarPhoneSetupReadiness._({
    required this.allowed,
    required this.reasons,
  });

  const CarPhoneSetupReadiness.allowed()
    : this._(allowed: true, reasons: const []);

  const CarPhoneSetupReadiness.required(List<String> reasons)
    : this._(allowed: false, reasons: reasons);

  final bool allowed;
  final List<String> reasons;
  String? get errorCode => allowed ? null : 'phone_setup_required';
  String get message => carPhoneSetupMessage;
}

abstract interface class CarLocationPermissionStatusReader {
  Future<LocationPermissionState> foregroundStatus();
  Future<LocationPermissionState> backgroundStatus();
}

abstract interface class CarPhoneSetupReadinessGate {
  Future<CarPhoneSetupReadiness> readinessFor(
    CarPhoneSetupOperation operation, {
    bool usesCurrentLocation = false,
  });
}

final class CarPhoneSetupGate implements CarPhoneSetupReadinessGate {
  const CarPhoneSetupGate(this._permissions);

  factory CarPhoneSetupGate.permissionHandler() =>
      const CarPhoneSetupGate(_PermissionHandlerStatusReader());

  final CarLocationPermissionStatusReader _permissions;

  @override
  Future<CarPhoneSetupReadiness> readinessFor(
    CarPhoneSetupOperation operation, {
    bool usesCurrentLocation = false,
  }) async {
    final needsLiveLocation = switch (operation) {
      CarPhoneSetupOperation.createRide ||
      CarPhoneSetupOperation.joinRide => usesCurrentLocation,
      CarPhoneSetupOperation.startRide ||
      CarPhoneSetupOperation.navigation ||
      CarPhoneSetupOperation.locationSharing => true,
    };
    if (!needsLiveLocation) return const CarPhoneSetupReadiness.allowed();

    final foreground = await _permissions.foregroundStatus();
    if (foreground != LocationPermissionState.granted) {
      return const CarPhoneSetupReadiness.required(['foregroundLocation']);
    }
    final background = await _permissions.backgroundStatus();
    if (background != LocationPermissionState.granted) {
      return const CarPhoneSetupReadiness.required(['backgroundLocation']);
    }
    return const CarPhoneSetupReadiness.allowed();
  }
}

final class _PermissionHandlerStatusReader
    implements CarLocationPermissionStatusReader {
  const _PermissionHandlerStatusReader();

  @override
  Future<LocationPermissionState> foregroundStatus() async =>
      _fromStatus(await Permission.locationWhenInUse.status);

  @override
  Future<LocationPermissionState> backgroundStatus() async =>
      _fromStatus(await Permission.locationAlways.status);

  LocationPermissionState _fromStatus(PermissionStatus status) {
    if (status.isGranted || status.isLimited) {
      return LocationPermissionState.granted;
    }
    if (status.isPermanentlyDenied || status.isRestricted) {
      return LocationPermissionState.permanentlyDenied;
    }
    return LocationPermissionState.denied;
  }
}
