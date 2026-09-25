import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/account/application/sign_in_prompt_controller.dart';
import 'package:ridegether_v2/features/account/data/sign_in_prompt_store.dart';

class MemorySignInPromptStore implements SignInPromptStore {
  DateTime? suppressedUntil;

  @override
  Future<DateTime?> readSuppressedUntil() async => suppressedUntil;

  @override
  Future<void> writeSuppressedUntil(DateTime value) async {
    suppressedUntil = value;
  }
}

void main() {
  final start = DateTime.utc(2026, 9, 25, 12);

  test('anonymous user gets one prompt per controller session', () async {
    final controller = SignInPromptController(
      store: MemorySignInPromptStore(),
      clock: () => start,
    );

    expect(await controller.shouldShow(isAnonymous: true), isTrue);
    expect(await controller.shouldShow(isAnonymous: true), isFalse);
  });

  test('dismissal persists through the exact 14-day deadline', () async {
    final store = MemorySignInPromptStore();
    var now = start;
    final firstSession = SignInPromptController(store: store, clock: () => now);

    expect(await firstSession.shouldShow(isAnonymous: true), isTrue);
    await firstSession.dismiss();

    now = start.add(const Duration(days: 13));
    expect(
      await SignInPromptController(
        store: store,
        clock: () => now,
      ).shouldShow(isAnonymous: true),
      isFalse,
    );

    now = start.add(const Duration(days: 14));
    expect(
      await SignInPromptController(
        store: store,
        clock: () => now,
      ).shouldShow(isAnonymous: true),
      isFalse,
    );

    now = start.add(const Duration(days: 14, microseconds: 1));
    expect(
      await SignInPromptController(
        store: store,
        clock: () => now,
      ).shouldShow(isAnonymous: true),
      isTrue,
    );
  });

  test('linking hides the prompt for the remainder of this session', () async {
    final controller = SignInPromptController(
      store: MemorySignInPromptStore(),
      clock: () => start,
    );

    expect(await controller.shouldShow(isAnonymous: true), isTrue);
    expect(await controller.shouldShow(isAnonymous: false), isFalse);
    expect(await controller.shouldShow(isAnonymous: true), isFalse);
  });
}
