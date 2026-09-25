import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../data/integrity_token_provider.dart';

/// Result of successfully obtaining a Play Integrity attestation for a
/// protected request. Both fields travel together — never send one without
/// the other.
typedef IntegrityAttestation = ({String integrityToken, String requestHash});

/// Builds the versioned canonical request representation an Integrity token
/// gets bound to, then asks the platform for a token.
///
/// This exact serialization MUST match
/// `supabase/functions/ride-api-v2/integrity.ts`'s
/// `canonicalizeIntegrityRequestV1` field-for-field. The backend never trusts
/// a client-supplied hash: it independently recomputes this same string from
/// its own server-verified data (including the JWT-verified user id, not any
/// client-supplied one) and compares it against what Google's decoded token
/// says was actually bound at token-request time.
class IntegrityRequestSigner {
  const IntegrityRequestSigner(this._tokenProvider);

  final IntegrityTokenProvider _tokenProvider;

  static String canonicalizeV1({
    required String operation,
    required String userId,
    required Map<String, String> fields,
  }) {
    final lines = [
      'ridegether-integrity-v1',
      'operation=$operation',
      'userId=$userId',
    ];
    fields.forEach((key, value) => lines.add('$key=$value'));
    return lines.join('\n');
  }

  /// Fixed-precision so both client and server serialize the same double
  /// identically regardless of Dart/JS number formatting differences.
  static String formatCoordinate(double value) => value.toStringAsFixed(6);

  /// Returns null if a token could not be obtained (never throws) — callers
  /// should simply omit the fields from their request in that case.
  Future<IntegrityAttestation?> attest({
    required String operation,
    required String userId,
    required Map<String, String> fields,
  }) async {
    final canonical = canonicalizeV1(
      operation: operation,
      userId: userId,
      fields: fields,
    );
    final requestHash = sha256.convert(utf8.encode(canonical)).toString();
    final token = await _tokenProvider.requestToken(requestHash);
    if (token == null) return null;
    return (integrityToken: token, requestHash: requestHash);
  }
}
