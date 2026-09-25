import 'package:flutter/foundation.dart';

import '../domain/entitlement_state.dart';

/// Caches the last-fetched entitlement snapshot for UI/display only. Never
/// fetches automatically — callers explicitly call [refresh] at the points
/// that actually need fresh data (e.g. app startup, resume when stale, after
/// purchase/restore), so this never turns into a per-screen network call.
/// The server remains the sole authorization boundary; this cache must never
/// be used to decide whether a feature is allowed.
class EntitlementController extends ChangeNotifier {
  EntitlementController(this._fetch);

  final Future<EntitlementState> Function() _fetch;

  EntitlementState? _state;
  EntitlementState? get state => _state;

  Future<void> refresh() async {
    final result = await _fetch();
    _state = result;
    notifyListeners();
  }
}
