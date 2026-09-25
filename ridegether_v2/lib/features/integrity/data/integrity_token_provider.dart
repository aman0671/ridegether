import 'package:flutter/services.dart';

/// Requests a Play Integrity Standard API token bound to [requestHash].
/// Never throws — resolves to null if unavailable (missing cloud project
/// config, provider not warmed up yet, non-Android platform, or any
/// platform-side failure). Phase 6 only ever observes the result.
abstract interface class IntegrityTokenProvider {
  Future<String?> requestToken(String requestHash);
}

class AndroidIntegrityTokenProvider implements IntegrityTokenProvider {
  const AndroidIntegrityTokenProvider();

  static const _channel = MethodChannel('app.ridegether.mobile/integrity');

  @override
  Future<String?> requestToken(String requestHash) async {
    try {
      return await _channel.invokeMethod<String>('requestToken', {
        'requestHash': requestHash,
      });
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
