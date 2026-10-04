import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/android_auto/application/car_phone_setup_gate.dart';
import 'package:ridegether_v2/features/navigation/application/location_permission_service.dart';

void main() {
  test(
    'Create and Join without current location need no permission reads',
    () async {
      final reader = _FakeStatusReader();
      final gate = CarPhoneSetupGate(reader);

      final create = await gate.readinessFor(CarPhoneSetupOperation.createRide);
      final join = await gate.readinessFor(CarPhoneSetupOperation.joinRide);

      expect(create.allowed, isTrue);
      expect(join.allowed, isTrue);
      expect(reader.foregroundReads, 0);
      expect(reader.backgroundReads, 0);
    },
  );

  test(
    'current-location origin is blocked by missing foreground permission',
    () async {
      final reader = _FakeStatusReader(
        foreground: LocationPermissionState.denied,
      );
      final readiness = await CarPhoneSetupGate(reader).readinessFor(
        CarPhoneSetupOperation.createRide,
        usesCurrentLocation: true,
      );

      expect(readiness.allowed, isFalse);
      expect(readiness.errorCode, 'phone_setup_required');
      expect(readiness.reasons, ['foregroundLocation']);
      expect(readiness.message, 'Complete setup on phone');
      expect(reader.foregroundReads, 1);
      expect(reader.backgroundReads, 0);
    },
  );

  test('start is blocked by missing background permission', () async {
    final reader = _FakeStatusReader(
      foreground: LocationPermissionState.granted,
      background: LocationPermissionState.denied,
    );
    final readiness = await CarPhoneSetupGate(reader)
        .readinessFor(CarPhoneSetupOperation.startRide);

    expect(readiness.allowed, isFalse);
    expect(readiness.reasons, ['backgroundLocation']);
    expect(reader.foregroundReads, 1);
    expect(reader.backgroundReads, 1);
  });

  test(
    'navigation and location sharing require both permission statuses',
    () async {
      for (final operation in const [
        CarPhoneSetupOperation.navigation,
        CarPhoneSetupOperation.locationSharing,
      ]) {
        final reader = _FakeStatusReader();
        final readiness = await CarPhoneSetupGate(reader)
            .readinessFor(operation);
        expect(readiness.allowed, isTrue);
        expect(reader.foregroundReads, 1);
        expect(reader.backgroundReads, 1);
      }
    },
  );
}

final class _FakeStatusReader implements CarLocationPermissionStatusReader {
  _FakeStatusReader({
    this.foreground = LocationPermissionState.granted,
    this.background = LocationPermissionState.granted,
  });

  final LocationPermissionState foreground;
  final LocationPermissionState background;
  int foregroundReads = 0;
  int backgroundReads = 0;

  @override
  Future<LocationPermissionState> foregroundStatus() async {
    foregroundReads++;
    return foreground;
  }

  @override
  Future<LocationPermissionState> backgroundStatus() async {
    backgroundReads++;
    return background;
  }
}
