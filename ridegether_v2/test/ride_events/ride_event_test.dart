import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';

const sosJson = <String, dynamic>{
  'id': 'event-1',
  'rideId': 'ride-1',
  'memberId': 'member-1',
  'type': 'sos',
  'status': 'open',
  'payload': {'severity': 'urgent'},
  'createdAt': '2026-09-21T02:59:00Z',
  'updatedAt': '2026-09-21T02:59:01Z',
};

void main() {
  test('parses backend talk events as group messages', () {
    final event = RideEvent.fromJson({
      'id': 'event-1',
      'rideId': 'ride-1',
      'memberId': 'member-1',
      'type': 'talk',
      'status': 'open',
      'payload': {
        'presetCode': 'break_5',
        'text': 'Break — 5 minutes',
        'category': 'break',
        'senderName': 'Aman Kumar',
      },
      'createdAt': '2026-09-19T10:00:00Z',
      'updatedAt': '2026-09-19T10:00:01Z',
    });

    expect(event.type, RideEventType.groupMessage);
    expect(event.isBreakMessage, isTrue);
    expect(event.senderName, 'Aman Kumar');
    expect(rideEventDisplayText(event), 'Break - 5 minutes');
  });

  test('rejects unknown event types and statuses', () {
    Map<String, dynamic> event({
      required String type,
      required String status,
    }) => {
      'id': 'event-1',
      'rideId': 'ride-1',
      'memberId': 'member-1',
      'type': type,
      'status': status,
      'createdAt': '2026-09-19T10:00:00Z',
    };

    expect(
      () => RideEvent.fromJson(event(type: 'unknown', status: 'open')),
      throwsFormatException,
    );
    expect(
      () => RideEvent.fromJson(event(type: 'sos', status: 'unknown')),
      throwsFormatException,
    );
  });

  test('parses per-rider acknowledgements and checks current member', () {
    final event = RideEvent.fromJson({
      ...sosJson,
      'acknowledgements': [
        {'memberId': 'member-a', 'acknowledgedAt': '2026-09-21T03:00:00Z'},
      ],
    });

    expect(event.acknowledgements, hasLength(1));
    expect(event.acknowledgements.single.eventId, 'event-1');
    expect(event.acknowledgements.single.memberId, 'member-a');
    expect(
      event.acknowledgements.single.acknowledgedAt,
      DateTime.utc(2026, 9, 21, 3),
    );
    expect(event.isAcknowledgedBy('member-a'), isTrue);
    expect(event.isAcknowledgedBy('member-b'), isFalse);
  });

  test('defaults acknowledgements for legacy events', () {
    final event = RideEvent.fromJson(sosJson);

    expect(event.acknowledgements, isEmpty);
    expect(event.isAcknowledgedBy('member-a'), isFalse);
  });

  test('exposes acknowledgements as an unmodifiable list', () {
    final event = RideEvent.fromJson({
      ...sosJson,
      'acknowledgements': [
        {'memberId': 'member-a', 'acknowledgedAt': '2026-09-21T03:00:00Z'},
      ],
    });

    expect(
      () => event.acknowledgements[0] = RideEventAcknowledgement(
        eventId: 'event-1',
        memberId: 'member-b',
        acknowledgedAt: DateTime.utc(2026, 9, 21, 3, 1),
      ),
      throwsUnsupportedError,
    );
    expect(event.isAcknowledgedBy('member-a'), isTrue);
  });

  test('rejects malformed acknowledgement timestamps', () {
    expect(
      () => RideEvent.fromJson({
        ...sosJson,
        'acknowledgements': [
          {'memberId': 'member-a', 'acknowledgedAt': 'not-a-timestamp'},
        ],
      }),
      throwsFormatException,
    );
  });
}
