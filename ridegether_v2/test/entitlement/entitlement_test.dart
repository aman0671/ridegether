import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/entitlement/application/entitlement_controller.dart';
import 'package:ridegether_v2/features/rides/data/ride_api.dart';

class _FakeRideApiClient implements RideApiClient {
  _FakeRideApiClient(this.response);
  Map<String, dynamic> response;
  Map<String, dynamic>? lastBody;

  @override
  Future<Map<String, dynamic>> invoke(Map<String, dynamic> body) async {
    lastBody = body;
    return response;
  }
}

void main() {
  group('RideApi entitlement response parsing', () {
    test('parses a free, unconsumed-trial response', () async {
      final client = _FakeRideApiClient({
        'effectivePlan': 'free',
        'trialConsumed': false,
        'trialExpiresAt': null,
        'entitlementValidUntil': null,
        'serverTime': '2026-09-24T00:00:00.000Z',
      });
      final api = RideApi(client);

      final state = await api.getEntitlementState();

      expect(client.lastBody, {'action': 'entitlement_state'});
      expect(state.effectivePlan, 'free');
      expect(state.trialConsumed, isFalse);
      expect(state.trialExpiresAt, isNull);
      expect(state.entitlementValidUntil, isNull);
      expect(state.serverTime, DateTime.parse('2026-09-24T00:00:00.000Z'));
    });

    test('parses non-null trial/entitlement timestamps', () async {
      final client = _FakeRideApiClient({
        'effectivePlan': 'trial',
        'trialConsumed': true,
        'trialExpiresAt': '2026-10-01T00:00:00.000Z',
        'entitlementValidUntil': '2026-10-01T00:00:00.000Z',
        'serverTime': '2026-09-24T00:00:00.000Z',
      });
      final api = RideApi(client);

      final state = await api.getEntitlementState();

      expect(state.effectivePlan, 'trial');
      expect(state.trialConsumed, isTrue);
      expect(state.trialExpiresAt, DateTime.parse('2026-10-01T00:00:00.000Z'));
      expect(
        state.entitlementValidUntil,
        DateTime.parse('2026-10-01T00:00:00.000Z'),
      );
    });
  });

  group('EntitlementController', () {
    test('does nothing until refresh() is called', () {
      var fetchCalls = 0;
      final controller = EntitlementController(() {
        fetchCalls++;
        return Future.value((
          effectivePlan: 'free',
          trialConsumed: false,
          trialExpiresAt: null,
          entitlementValidUntil: null,
          serverTime: DateTime.utc(2026, 9, 24),
        ));
      });

      expect(controller.state, isNull);
      expect(fetchCalls, 0);
    });

    test('refresh() fetches once and updates cached state', () async {
      const fetched = (
        effectivePlan: 'premium',
        trialConsumed: true,
        trialExpiresAt: null,
        entitlementValidUntil: null,
        serverTime: null,
      );
      var fetchCalls = 0;
      final controller = EntitlementController(() {
        fetchCalls++;
        return Future.value((
          effectivePlan: fetched.effectivePlan,
          trialConsumed: fetched.trialConsumed,
          trialExpiresAt: fetched.trialExpiresAt,
          entitlementValidUntil: fetched.entitlementValidUntil,
          serverTime: DateTime.utc(2026, 9, 24),
        ));
      });
      var notified = 0;
      controller.addListener(() => notified++);

      await controller.refresh();

      expect(fetchCalls, 1);
      expect(notified, 1);
      expect(controller.state!.effectivePlan, 'premium');
      expect(controller.state!.trialConsumed, isTrue);
    });
  });
}
