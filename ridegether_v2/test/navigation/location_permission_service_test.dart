import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';

class _FakePermissionAdapter implements LocationPermissionAdapter {
  _FakePermissionAdapter({
    this.foreground = LocationPermissionState.granted,
    this.backgroundStatusValue = LocationPermissionState.denied,
    this.backgroundRequestValue = LocationPermissionState.granted,
  });

  final LocationPermissionState foreground;
  final LocationPermissionState backgroundStatusValue;
  final LocationPermissionState backgroundRequestValue;
  final List<String> calls = <String>[];

  @override
  Future<LocationPermissionState> requestForeground() async {
    calls.add('foreground');
    return foreground;
  }

  @override
  Future<LocationPermissionState> backgroundStatus() async {
    calls.add('backgroundStatus');
    return backgroundStatusValue;
  }

  @override
  Future<LocationPermissionState> requestBackground() async {
    calls.add('backgroundRequest');
    return backgroundRequestValue;
  }
}

void main() {
  test(
    'discloses after foreground and status before background request',
    () async {
      final adapter = _FakePermissionAdapter();

      final result = await LocationPermissionService(adapter)
          .ensureNavigationPermission(
            requestDisclosure: () async {
              adapter.calls.add('disclosure');
              return true;
            },
          );

      expect(result, LocationPermissionResult.granted);
      expect(adapter.calls, [
        'foreground',
        'backgroundStatus',
        'disclosure',
        'backgroundRequest',
      ]);
    },
  );

  test('Not now stops before background request', () async {
    final adapter = _FakePermissionAdapter(
      backgroundStatusValue: LocationPermissionState.denied,
    );

    final result = await LocationPermissionService(adapter)
        .ensureNavigationPermission(
          requestDisclosure: () async {
            adapter.calls.add('disclosure');
            return false;
          },
        );

    expect(result, LocationPermissionResult.cancelled);
    expect(adapter.calls, ['foreground', 'backgroundStatus', 'disclosure']);
  });

  test('already granted background skips disclosure and request', () async {
    final adapter = _FakePermissionAdapter(
      backgroundStatusValue: LocationPermissionState.granted,
    );

    expect(
      await LocationPermissionService(adapter).ensureNavigationPermission(
        requestDisclosure: () async {
          adapter.calls.add('disclosure');
          return true;
        },
      ),
      LocationPermissionResult.granted,
    );
    expect(adapter.calls, ['foreground', 'backgroundStatus']);
  });

  test(
    'does not check or request background after foreground denial',
    () async {
      final adapter = _FakePermissionAdapter(
        foreground: LocationPermissionState.denied,
        backgroundStatusValue: LocationPermissionState.granted,
      );

      expect(
        await LocationPermissionService(adapter).ensureNavigationPermission(
          requestDisclosure: () async {
            adapter.calls.add('disclosure');
            return true;
          },
        ),
        LocationPermissionResult.denied,
      );
      expect(adapter.calls, ['foreground']);
    },
  );

  test('background denial after Continue remains denied', () async {
    final adapter = _FakePermissionAdapter(
      backgroundRequestValue: LocationPermissionState.permanentlyDenied,
    );

    expect(
      await LocationPermissionService(adapter).ensureNavigationPermission(
        requestDisclosure: () async {
          adapter.calls.add('disclosure');
          return true;
        },
      ),
      LocationPermissionResult.permanentlyDenied,
    );
    expect(adapter.calls, [
      'foreground',
      'backgroundStatus',
      'disclosure',
      'backgroundRequest',
    ]);
  });
}
