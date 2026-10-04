import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/navigation/infrastructure/google_navigation_host.dart';

void main() {
  test('navigation map disables 3D buildings', () async {
    final controller = _FakeNavigationMapPowerController();

    await configureNavigationMapForEfficiency(controller);

    expect(controller.buildingsEnabledValues, <bool>[false]);
  });
}

class _FakeNavigationMapPowerController
    implements NavigationMapPowerController {
  final List<bool> buildingsEnabledValues = <bool>[];

  @override
  Future<void> setBuildingsEnabled(bool enabled) async {
    buildingsEnabledValues.add(enabled);
  }
}
