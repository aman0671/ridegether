import '../data/sign_in_prompt_store.dart';

class SignInPromptController {
  SignInPromptController({
    required this._store,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const suppressionDuration = Duration(days: 14);

  final SignInPromptStore _store;
  final DateTime Function() _clock;
  bool _shownThisSession = false;
  bool _linkedThisSession = false;

  Future<bool> shouldShow({required bool isAnonymous}) async {
    if (!isAnonymous) {
      _linkedThisSession = true;
      return false;
    }
    if (_linkedThisSession || _shownThisSession) return false;

    _shownThisSession = true;
    try {
      final deadline = await _store.readSuppressedUntil();
      if (deadline != null && !_clock().isAfter(deadline)) {
        _shownThisSession = false;
        return false;
      }
      return true;
    } on Object {
      _shownThisSession = false;
      return false;
    }
  }

  Future<void> dismiss() async {
    _shownThisSession = true;
    await _store.writeSuppressedUntil(_clock().add(suppressionDuration));
  }
}
