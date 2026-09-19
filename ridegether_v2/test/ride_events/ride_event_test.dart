import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/ride_events/domain/ride_event.dart';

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
      },
      'createdAt': '2026-09-19T10:00:00Z',
      'updatedAt': '2026-09-19T10:00:01Z',
    });

    expect(event.type, RideEventType.groupMessage);
    expect(event.isBreakMessage, isTrue);
    expect(rideEventDisplayText(event), 'Break — 5 minutes');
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
}
