import 'package:permission_handler/permission_handler.dart';

enum LocationPermissionResult { granted, denied, permanentlyDenied, cancelled }

enum LocationPermissionState { granted, denied, permanentlyDenied }

abstract interface class LocationPermissionAdapter {
  Future<LocationPermissionState> requestForeground();
  Future<LocationPermissionState> backgroundStatus();
  Future<LocationPermissionState> requestBackground();
}

typedef RequestBackgroundLocationDisclosure = Future<bool> Function();

class LocationPermissionService {
  const LocationPermissionService(this._adapter);

  factory LocationPermissionService.permissionHandler() =>
      const LocationPermissionService(PermissionHandlerLocationAdapter());

  final LocationPermissionAdapter _adapter;

  Future<LocationPermissionResult> ensureNavigationPermission({
    required RequestBackgroundLocationDisclosure requestDisclosure,
  }) async {
    final foreground = await _adapter.requestForeground();
    if (foreground != LocationPermissionState.granted) {
      return _toResult(foreground);
    }

    final background = await _adapter.backgroundStatus();
    if (background == LocationPermissionState.granted) {
      return LocationPermissionResult.granted;
    }

    if (!await requestDisclosure()) {
      return LocationPermissionResult.cancelled;
    }

    final requestedBackground = await _adapter.requestBackground();
    return _toResult(requestedBackground);
  }

  LocationPermissionResult _toResult(LocationPermissionState state) {
    return switch (state) {
      LocationPermissionState.granted => LocationPermissionResult.granted,
      LocationPermissionState.denied => LocationPermissionResult.denied,
      LocationPermissionState.permanentlyDenied =>
        LocationPermissionResult.permanentlyDenied,
    };
  }
}

class PermissionHandlerLocationAdapter implements LocationPermissionAdapter {
  const PermissionHandlerLocationAdapter();

  @override
  Future<LocationPermissionState> requestForeground() async =>
      _fromStatus(await Permission.locationWhenInUse.request());

  @override
  Future<LocationPermissionState> backgroundStatus() async =>
      _fromStatus(await Permission.locationAlways.status);

  @override
  Future<LocationPermissionState> requestBackground() async =>
      _fromStatus(await Permission.locationAlways.request());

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
