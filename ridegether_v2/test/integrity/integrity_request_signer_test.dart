import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/integrity/application/integrity_request_signer.dart';
import 'package:ridegether_v2/features/integrity/data/integrity_token_provider.dart';

class _FakeTokenProvider implements IntegrityTokenProvider {
  _FakeTokenProvider({this.tokenToReturn});
  final String? tokenToReturn;
  final requestedHashes = <String>[];

  @override
  Future<String?> requestToken(String requestHash) async {
    requestedHashes.add(requestHash);
    return tokenToReturn;
  }
}

void main() {
  group('IntegrityRequestSigner.canonicalizeV1', () {
    test('is deterministic for identical inputs', () {
      final a = IntegrityRequestSigner.canonicalizeV1(
        operation: 'create',
        userId: 'user-1',
        fields: {'originName': 'Origin', 'destinationName': 'Destination'},
      );
      final b = IntegrityRequestSigner.canonicalizeV1(
        operation: 'create',
        userId: 'user-1',
        fields: {'originName': 'Origin', 'destinationName': 'Destination'},
      );
      expect(a, b);
    });

    test(
      'changing a protected field after the hash was generated produces a mismatch',
      () async {
        final original = IntegrityRequestSigner.canonicalizeV1(
          operation: 'create',
          userId: 'user-1',
          fields: {'destinationName': 'Destination A'},
        );
        final tampered = IntegrityRequestSigner.canonicalizeV1(
          operation: 'create',
          userId: 'user-1',
          fields: {'destinationName': 'Destination B (swapped)'},
        );
        expect(original == tampered, isFalse);

        final signerA = IntegrityRequestSigner(
          _FakeTokenProvider(tokenToReturn: 'token'),
        );
        final attestationA = await signerA.attest(
          operation: 'create',
          userId: 'user-1',
          fields: {'destinationName': 'Destination A'},
        );
        final signerB = IntegrityRequestSigner(
          _FakeTokenProvider(tokenToReturn: 'token'),
        );
        final attestationB = await signerB.attest(
          operation: 'create',
          userId: 'user-1',
          fields: {'destinationName': 'Destination B (swapped)'},
        );
        expect(
          attestationA!.requestHash == attestationB!.requestHash,
          isFalse,
        );
      },
    );
  });

  test('formatCoordinate produces stable fixed-precision text', () {
    expect(IntegrityRequestSigner.formatCoordinate(12.9716), '12.971600');
    expect(IntegrityRequestSigner.formatCoordinate(-77.5), '-77.500000');
  });

  group('IntegrityRequestSigner.attest', () {
    test('returns null when the token provider has no token, never throws', () async {
      final signer = IntegrityRequestSigner(_FakeTokenProvider());
      final result = await signer.attest(
        operation: 'create',
        userId: 'user-1',
        fields: const {},
      );
      expect(result, isNull);
    });

    test('returns the token bound to the computed request hash', () async {
      final provider = _FakeTokenProvider(tokenToReturn: 'the-token');
      final signer = IntegrityRequestSigner(provider);
      final result = await signer.attest(
        operation: 'create',
        userId: 'user-1',
        fields: {'originName': 'Origin'},
      );
      expect(result!.integrityToken, 'the-token');
      expect(provider.requestedHashes, [result.requestHash]);
      expect(result.requestHash, hasLength(64)); // sha256 hex digest
    });
  });
}
