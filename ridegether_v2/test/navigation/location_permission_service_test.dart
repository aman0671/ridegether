import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';

class _FakePermissionAdapter implements LocationPermissionAdapter {
  _FakePermissionAdapter({required this.foreground, required this.background});

  final LocationPermissionState foreground;
  final LocationPermissionState background;
  final List<String> calls = <String>[];

  @override
  Future<LocationPermissionState> requestForeground() async {
    calls.add('foreground');
    return foreground;
  }

  @override
  Future<LocationPermissionState> requestBackground() async {
    calls.add('background');
    return background;
  }
}

void main() {
  test(
    'requests background permission only after foreground succeeds',
    () async {
      final adapter = _FakePermissionAdapter(
        foreground: LocationPermissionState.granted,
        background: LocationPermissionState.granted,
      );

      final result = await LocationPermissionService(adapter)
          .ensureNavigationPermission();

      expect(result, LocationPermissionResult.granted);
      expect(adapter.calls, <String>['foreground', 'background']);
    },
  );

  test('does not request background after foreground denial', () async {
    final adapter = _FakePermissionAdapter(
      foreground: LocationPermissionState.denied,
      background: LocationPermissionState.granted,
    );

    final result = await LocationPermissionService(adapter)
        .ensureNavigationPermission();

    expect(result, LocationPermissionResult.denied);
    expect(adapter.calls, <String>['foreground']);
  });

  test('preserves permanent denial from either permission', () async {
    final foregroundAdapter = _FakePermissionAdapter(
      foreground: LocationPermissionState.permanentlyDenied,
      background: LocationPermissionState.granted,
    );
    final backgroundAdapter = _FakePermissionAdapter(
      foreground: LocationPermissionState.granted,
      background: LocationPermissionState.permanentlyDenied,
    );

    expect(
      await LocationPermissionService(foregroundAdapter)
          .ensureNavigationPermission(),
      LocationPermissionResult.permanentlyDenied,
    );
    expect(
      await LocationPermissionService(backgroundAdapter)
          .ensureNavigationPermission(),
      LocationPermissionResult.permanentlyDenied,
    );
  });
}
