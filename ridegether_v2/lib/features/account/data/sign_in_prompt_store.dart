import 'package:shared_preferences/shared_preferences.dart';

abstract interface class SignInPromptStore {
  Future<DateTime?> readSuppressedUntil();
  Future<void> writeSuppressedUntil(DateTime deadline);
}

class SharedPreferencesSignInPromptStore implements SignInPromptStore {
  SharedPreferencesSignInPromptStore(this._preferences);

  static const suppressionKey = 'account_prompt_suppressed_until_v1';

  final SharedPreferences _preferences;

  @override
  Future<DateTime?> readSuppressedUntil() async {
    final milliseconds = _preferences.getInt(suppressionKey);
    if (milliseconds == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);
  }

  @override
  Future<void> writeSuppressedUntil(DateTime deadline) async {
    await _preferences.setInt(
      suppressionKey,
      deadline.toUtc().millisecondsSinceEpoch,
    );
  }
}
