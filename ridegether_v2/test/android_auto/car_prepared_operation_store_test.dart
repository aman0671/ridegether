import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/android_auto/data/car_prepared_operation_store.dart';
import 'package:ridegether_v2/features/android_auto/domain/car_prepared_operation.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final draft = ValidatedRideDraft(
    draftId: 'draft-1',
    revision: 4,
    kind: PreparedOperationKind.create,
    userId: 'user-1',
    payload: {
      'originName': 'Home',
      'destinationName': 'Cafe',
      'routeToken': 'route-1',
    },
    summary: CarPreparedSummary(
      title: 'Create ride',
      primaryText: 'Home to Cafe',
      secondaryText: '12 min · 8.2 km',
    ),
    validatedAt: DateTime.utc(2026, 9, 30, 10),
  );

  test('round trips a car-ready Create draft and UTC expiry', () {
    final record = CarPreparedOperationRecord(
      draft: draft,
      handoff: CarHandoff(
        handoffId: 'handoff-1',
        draftId: draft.draftId,
        draftRevision: draft.revision,
        state: CarHandoffState.carReady,
        readyAt: DateTime.utc(2026, 9, 30, 10, 5),
        expiresAt: DateTime.utc(2026, 9, 30, 10, 20),
      ),
    );

    final decoded = CarPreparedOperationRecord.fromJson(record.toJson());

    expect(decoded, record);
    expect(decoded.handoff!.expiresAt.isUtc, isTrue);
  });

  test('round trips typed unresolved Start execution', () {
    final record = CarPreparedOperationRecord(
      draft: draft,
      execution: CarExecutionState(
        operationId: '123e4567-e89b-42d3-a456-426614174099',
        operationType: CarExecutionType.start,
        requestHash: 'a' * 64,
        status: CarExecutionStatus.retryableFailure,
        errorCode: 'network_error',
        retryable: true,
        rideId: 'ride-1',
        memberId: 'member-1',
      ),
    );

    final decoded = CarPreparedOperationRecord.fromJson(record.toJson());

    expect(decoded.execution!.operationType, CarExecutionType.start);
    expect(decoded.execution!.operationId, record.execution!.operationId);
  });

  test('rejects credentials anywhere in the persisted payload', () {
    expect(
      () => ValidatedRideDraft(
        draftId: 'draft-2',
        revision: 1,
        kind: PreparedOperationKind.join,
        userId: 'user-1',
        payload: const {
          'code': 'ABC123',
          'nested': {'refreshToken': 'must-not-persist'},
        },
        summary: const CarPreparedSummary(
          title: 'Join ride',
          primaryText: 'ABC123',
        ),
        validatedAt: DateTime.utc(2026, 9, 30),
      ),
      throwsFormatException,
    );
  });

  test('shared preferences store survives recreation', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final first = SharedPreferencesCarPreparedOperationStore(preferences);
    final record = CarPreparedOperationRecord(draft: draft);

    await first.write(record);
    final second = SharedPreferencesCarPreparedOperationStore(preferences);

    expect(await second.read(), record);
    await second.clear();
    expect(await first.read(), isNull);
  });

  test('malformed stored data is ignored without throwing', () async {
    SharedPreferences.setMockInitialValues({
      'android_auto.prepared_operation.v1': '{not-json',
    });
    final preferences = await SharedPreferences.getInstance();

    expect(
      await SharedPreferencesCarPreparedOperationStore(preferences).read(),
      isNull,
    );
  });

  test(
    'migrates a legacy pending Start record with its operation type',
    () async {
      SharedPreferences.setMockInitialValues({
        'android_auto.pending_operations.v1':
            '[{"operationId":"123e4567-e89b-42d3-a456-426614174088",'
            '"type":"startRide","requestHash":"${'b' * 64}",'
            '"rideId":"ride-1","memberId":"member-1"}]',
      });
      final preferences = await SharedPreferences.getInstance();
      final store = SharedPreferencesCarPreparedOperationStore(preferences);

      final migrated = await store.read();

      expect(migrated!.execution!.operationType, CarExecutionType.start);
      expect(
        migrated.execution!.operationId,
        '123e4567-e89b-42d3-a456-426614174088',
      );
      expect(
        preferences.containsKey('android_auto.pending_operations.v1'),
        isFalse,
      );
    },
  );
}
