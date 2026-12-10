import 'dart:async';

import 'package:geolocator/geolocator.dart';

class DeviceLocation {
  const DeviceLocation({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;
}

class CurrentLocationException implements Exception {
  const CurrentLocationException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract interface class CurrentLocationProvider {
  Future<DeviceLocation> getCurrentLocation();
}

class GeolocatorCurrentLocationProvider implements CurrentLocationProvider {
  const GeolocatorCurrentLocationProvider();

  @override
  Future<DeviceLocation> getCurrentLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const CurrentLocationException(
        'Turn on device location, then try again.',
      );
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied) {
      throw const CurrentLocationException(
        'Allow location access to use your current location.',
      );
    }
    if (permission == LocationPermission.deniedForever) {
      throw const CurrentLocationException(
        'Enable location permission in app settings, then try again.',
      );
    }

    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      return DeviceLocation(
        latitude: position.latitude,
        longitude: position.longitude,
      );
    } on TimeoutException {
      throw const CurrentLocationException(
        'Could not get a GPS fix. Move outdoors and try again.',
      );
    } catch (_) {
      throw const CurrentLocationException(
        'Could not get your current location. Please try again.',
      );
    }
  }
}

/// Reads a fresh location for Android Auto without ever requesting permission.
class CarCurrentLocationProvider implements CurrentLocationProvider {
  const CarCurrentLocationProvider();

  @override
  Future<DeviceLocation> getCurrentLocation() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const CurrentLocationException('location_unavailable');
    }
    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      throw const CurrentLocationException('phone_setup_required');
    }
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      return DeviceLocation(
        latitude: position.latitude,
        longitude: position.longitude,
      );
    } on TimeoutException {
      throw const CurrentLocationException('location_unavailable');
    } on Object {
      throw const CurrentLocationException('location_unavailable');
    }
  }
}
