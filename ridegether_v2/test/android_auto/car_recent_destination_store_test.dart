import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/android_auto/data/car_recent_destination_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences preferences;
  late SharedPreferencesCarRecentDestinationStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    store = SharedPreferencesCarRecentDestinationStore(preferences);
  });

  test(
    'keeps five most-recent destinations and moves duplicates to front',
    () async {
      for (var index = 1; index <= 6; index++) {
        await store.save(
          'user-1',
          CarRecentDestination(placeId: 'place-$index', name: 'Place $index'),
        );
      }
      await store.save(
        'user-1',
        const CarRecentDestination(placeId: 'place-4', name: 'Place Four'),
      );

      final destinations = await store.read('user-1');

      expect(destinations.map((value) => value.placeId), [
        'place-4',
        'place-6',
        'place-5',
        'place-3',
        'place-2',
      ]);
      expect(destinations.first.name, 'Place Four');
    },
  );

  test('recent destinations are isolated to the current user', () async {
    await store.save(
      'user-1',
      const CarRecentDestination(placeId: 'place-1', name: 'Place One'),
    );

    expect(await store.read('user-2'), isEmpty);

    await store.save(
      'user-2',
      const CarRecentDestination(placeId: 'place-2', name: 'Place Two'),
    );
    expect(await store.read('user-1'), isEmpty);
    expect((await store.read('user-2')).single.placeId, 'place-2');
  });

  test(
    'persisted recent destinations contain no route or location payload',
    () async {
      await store.save(
        'user-1',
        const CarRecentDestination(placeId: 'place-1', name: 'Place One'),
      );

      final encoded = preferences.getString(
        SharedPreferencesCarRecentDestinationStore.key,
      )!;

      expect(encoded, contains('placeId'));
      expect(encoded, contains('Place One'));
      expect(encoded, isNot(contains('latitude')));
      expect(encoded, isNot(contains('longitude')));
      expect(encoded, isNot(contains('routeToken')));
      expect(encoded, isNot(contains('rideCode')));
    },
  );
}
