import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/ride_alerts/application/ride_alert_platform.dart';
import 'package:ridegether_v2/features/ride_alerts/domain/pending_sos_acknowledgement.dart';
import 'package:ridegether_v2/features/ride_alerts/infrastructure/android_ride_alert_platform.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';
import 'package:ridegether_v2/features/ride_events/domain/sos_route_summary.dart';
import 'package:ridegether_v2/features/rides/domain/ride_location_snapshot.dart';

const _methodChannel = MethodChannel('app.ridegether.mobile/ride_alerts');
const _actionChannel = EventChannel('app.ridegether.mobile/ride_alert_actions');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  late Map<String, Object? Function(MethodCall)> handlers;
  late AndroidRideAlertPlatform platform;

  void handle(String method, Object? Function(MethodCall call) handler) {
    handlers[method] = handler;
  }

  setUp(() {
    calls = [];
    handlers = {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_methodChannel, (call) async {
          calls.add(call);
          final handler = handlers[call.method];
          return handler == null ? null : handler(call);
        });
    platform = AndroidRideAlertPlatform();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_methodChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(_actionChannel, null);
  });

  test('startRide sends the exact ride and member identity keys', () async {
    await platform.startRide(rideId: 'ride-1', memberId: 'me');
    expect(calls.single.method, 'startRide');
    expect(calls.single.arguments, {'rideId': 'ride-1', 'memberId': 'me'});
  });

  test(
    'stopRide and endRide invoke their own methods with no ride data',
    () async {
      await platform.stopRide();
      await platform.endRide();
      expect(calls.map((c) => c.method), ['stopRide', 'endRide']);
    },
  );

  test('playMessage sends eventId, sender and text', () async {
    await platform.playMessage(
      eventId: 'm1',
      sender: 'Aman',
      text: 'Slow down',
    );
    expect(calls.single.method, 'playMessage');
    expect(calls.single.arguments, {
      'eventId': 'm1',
      'sender': 'Aman',
      'text': 'Slow down',
    });
  });

  test('prepareRideRecovery stores identity without starting alerts', () async {
    await platform.prepareRideRecovery(rideId: 'ride-1', memberId: 'me');

    expect(calls.single.method, 'prepareRideRecovery');
    expect(calls.single.arguments, {'rideId': 'ride-1', 'memberId': 'me'});
  });

  test(
    'activateSos and updateSos send the presentation label wire keys',
    () async {
      final alert = SosAlertPresentation(
        eventId: 'a',
        senderMemberId: 'other',
        senderName: 'Aman Kumar',
        isOwn: false,
        acknowledged: false,
        pendingSync: false,
        resolved: false,
        location: null,
        locationAge: null,
        routeSummary: null,
        routeAge: null,
      );
      await platform.activateSos(alert);
      await platform.updateSos(alert);
      expect(calls.map((c) => c.method), ['activateSos', 'updateSos']);
      for (final call in calls) {
        expect(call.arguments, {
          'eventId': 'a',
          'senderName': 'Aman Kumar',
          'isOwn': false,
          'acknowledged': false,
          'pendingSync': false,
          'locationLabel': 'Rider location unavailable',
          'routeLabel': 'Route distance unavailable',
        });
      }
    },
  );

  test(
    'acknowledgeSosLocally sends epoch millis for the acknowledgement time',
    () async {
      final acknowledgedAt = DateTime.utc(2026, 9, 21, 10, 30);
      await platform.acknowledgeSosLocally(
        PendingSosAcknowledgement(
          rideId: 'ride-1',
          eventId: 'a',
          memberId: 'me',
          acknowledgedAt: acknowledgedAt,
        ),
      );
      expect(calls.single.method, 'acknowledgeSosLocally');
      expect(calls.single.arguments, {
        'rideId': 'ride-1',
        'eventId': 'a',
        'memberId': 'me',
        'acknowledgedAtEpochMs': acknowledgedAt.millisecondsSinceEpoch,
      });
    },
  );

  test('resolveSos sends the event id', () async {
    await platform.resolveSos('a');
    expect(calls.single.arguments, {'eventId': 'a'});
  });

  test('completeAcknowledgement sends eventId and memberId only', () async {
    await platform.completeAcknowledgement(
      PendingSosAcknowledgement(
        rideId: 'ride-1',
        eventId: 'a',
        memberId: 'me',
        acknowledgedAt: DateTime.utc(2026, 9, 21),
      ),
    );
    expect(calls.single.arguments, {'eventId': 'a', 'memberId': 'me'});
  });

  test(
    'pendingAcknowledgements parses native epoch-millis records as UTC',
    () async {
      handle(
        'pendingAcknowledgements',
        (_) => [
          {
            'rideId': 'ride-1',
            'eventId': 'a',
            'memberId': 'me',
            'acknowledgedAtEpochMs': DateTime.utc(
              2026,
              9,
              21,
              10,
            ).millisecondsSinceEpoch,
          },
        ],
      );
      final pending = await platform.pendingAcknowledgements();
      expect(pending.single.rideId, 'ride-1');
      expect(pending.single.eventId, 'a');
      expect(pending.single.memberId, 'me');
      expect(pending.single.acknowledgedAt, DateTime.utc(2026, 9, 21, 10));
      expect(pending.single.acknowledgedAt.isUtc, isTrue);
    },
  );

  test('loadSnapshot returns null when the native store is empty', () async {
    handle('loadSnapshot', (_) => null);
    expect(await platform.loadSnapshot(), isNull);
  });

  test(
    'saveSnapshot and loadSnapshot round-trip every field through JSON',
    () async {
      String? storedJson;
      handle('saveSnapshot', (call) {
        storedJson = (call.arguments as Map)['json'] as String;
        return null;
      });
      handle('loadSnapshot', (_) => storedJson);

      final event = RideEvent.fromJson({
        'id': 'a',
        'rideId': 'ride-1',
        'memberId': 'other',
        'type': 'sos',
        'status': 'open',
        'createdAt': '2026-09-21T10:00:00.000Z',
        'updatedAt': '2026-09-21T10:00:05.000Z',
        'payload': {'text': 'help'},
        'latitude': 12.9,
        'longitude': 77.5,
        'acknowledgements': [
          {
            'eventId': 'a',
            'memberId': 'someone',
            'acknowledgedAt': '2026-09-21T10:00:10.000Z',
          },
        ],
      });
      final location = RideLocationSnapshot(
        rideId: 'ride-1',
        memberId: 'me',
        latitude: 12.91,
        longitude: 77.51,
        recordedAt: DateTime.utc(2026, 9, 21, 10, 1),
      );
      final snapshot = RideAlertSnapshot(
        rideId: 'ride-1',
        memberId: 'me',
        events: [event],
        handledMessageIds: ['m1'],
        acknowledgedEventIds: ['a'],
        pendingAcknowledgements: [
          PendingSosAcknowledgement(
            rideId: 'ride-1',
            eventId: 'a',
            memberId: 'me',
            acknowledgedAt: DateTime.utc(2026, 9, 21, 10, 2),
            syncError: 'not a member',
          ),
        ],
        routes: {
          'a': CachedSosRoute(
            summary: SosRouteSummary(
              eventId: 'a',
              distanceM: 4500,
              durationS: 500,
              sosLocationRecordedAt: DateTime.utc(2026, 9, 21, 10),
              receiverLocationRecordedAt: DateTime.utc(2026, 9, 21, 10, 1),
              calculatedAt: DateTime.utc(2026, 9, 21, 10, 1, 1),
            ),
            receiver: location,
            sender: null,
            requestedAt: DateTime.utc(2026, 9, 21, 10, 1),
          ),
        },
        locations: {'me': location},
        memberNames: {'me': 'My Name', 'other': 'Other Name'},
      );

      await platform.saveSnapshot(snapshot);
      expect(storedJson, isNotNull);
      final restored = await platform.loadSnapshot();

      expect(restored, isNotNull);
      expect(restored!.rideId, 'ride-1');
      expect(restored.memberId, 'me');
      expect(restored.events.single.id, 'a');
      expect(restored.events.single.isAcknowledgedBy('someone'), isTrue);
      expect(restored.handledMessageIds, {'m1'});
      expect(restored.acknowledgedEventIds, {'a'});
      expect(restored.pendingAcknowledgements.single.syncError, 'not a member');
      expect(restored.routes['a']!.summary.distanceM, 4500);
      expect(restored.routes['a']!.sender, isNull);
      expect(restored.locations['me']!.latitude, 12.91);
      expect(restored.memberNames, {'me': 'My Name', 'other': 'Other Name'});
    },
  );

  test('unknown or malformed native actions are dropped, not thrown', () async {
    final received = <RideAlertAction>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          _actionChannel,
          MockStreamHandler.inline(
            onListen: (arguments, events) {
              events.success({'type': 'acknowledge', 'eventId': 'a'});
              events.success({'type': 'showRider', 'eventId': 'b'});
              events.success({
                'type': 'selectPreset',
                'presetCode': 'slow_down',
              });
              events.success({'type': 'submitVoiceText', 'text': 'On my way'});
              events.success({
                'type': 'setNavigationAudioMuted',
                'muted': false,
              });
              events.success({'type': 'endNavigation'});
              events.success({'type': 'unknown'});
              events.success({'type': 'acknowledge', 'eventId': 42});
              events.success('not a map');
            },
          ),
        );

    final subscription = platform.actions.listen(received.add);
    await Future<void>.delayed(Duration.zero);
    await subscription.cancel();

    expect(received, [
      isA<AcknowledgeSos>().having((a) => a.eventId, 'eventId', 'a'),
      isA<ShowSosRider>().having((a) => a.eventId, 'eventId', 'b'),
      isA<SelectMessagePreset>().having(
        (a) => a.presetCode,
        'presetCode',
        'slow_down',
      ),
      isA<SubmitVoiceText>().having((a) => a.text, 'text', 'On my way'),
      isA<SetNavigationAudioMuted>().having((a) => a.muted, 'muted', isFalse),
      isA<EndNavigation>(),
    ]);
  });
}
