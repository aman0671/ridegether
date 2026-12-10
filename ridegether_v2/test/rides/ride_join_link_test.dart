import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ridegether_v2/features/rides/domain/ride_join_link.dart';
import 'package:zxing2/qrcode.dart' as zxing;

void main() {
  test('canonical query links and legacy ride paths normalize the code', () {
    expect(
      RideJoinLink.codeFromUri(
        Uri.parse('https://ridegether.netlify.app/?ride=abcd-1234'),
      ),
      'ABCD-1234',
    );
    expect(
      RideJoinLink.codeFromUri(
        Uri.parse('https://ridegether.netlify.app/ride/ABCD1234'),
      ),
      'ABCD-1234',
    );
  });

  test('scanner accepts a canonical link or a raw ride code', () {
    expect(RideJoinLink.codeFromScannedValue('abcd-1234'), 'ABCD-1234');
    expect(
      RideJoinLink.codeFromScannedValue(
        'https://ridegether.netlify.app/?ride=ABCD-1234',
      ),
      'ABCD-1234',
    );
    expect(
      RideJoinLink.codeFromScannedValue(
        'https://attacker.example/?ride=ABCD-1234',
      ),
      isNull,
    );
  });

  test('rejects unsupported hosts, schemes, and malformed codes', () {
    for (final value in [
      'http://ridegether.netlify.app/?ride=ABCD-1234',
      'https://other.example/?ride=ABCD-1234',
      'https://ridegether.netlify.app/?ride=ABC-1234',
      'https://ridegether.netlify.app/?ride=ABCD12345',
    ]) {
      expect(RideJoinLink.codeFromUri(Uri.parse(value)), isNull);
    }
  });

  test('share URL preserves the deployed query format', () {
    expect(
      RideJoinLink.shareUrl('abcd1234'),
      'https://ridegether.netlify.app/?ride=ABCD-1234',
    );
  });

  test('car share QR matrix encodes the exact phone Join URL', () {
    for (final code in ['abcd1234', 'Z9Y8-X7W6']) {
      final modules = RideJoinLink.qrModules(code);
      expect(modules.length, inInclusiveRange(21, 57));
      expect(modules.every((row) => row.length == modules.length), isTrue);

      const imageSize = 384;
      const quietZone = 4;
      final totalModules = modules.length + quietZone * 2;
      final modulePixels = imageSize ~/ totalModules;
      final offset = (imageSize - totalModules * modulePixels) ~/ 2;
      final pixels = Int32List(imageSize * imageSize)
        ..fillRange(0, imageSize * imageSize, -1);
      for (var row = 0; row < modules.length; row++) {
        for (var column = 0; column < modules.length; column++) {
          if (!modules[row][column]) continue;
          final left = offset + (column + quietZone) * modulePixels;
          final top = offset + (row + quietZone) * modulePixels;
          for (var y = top; y < top + modulePixels; y++) {
            for (var x = left; x < left + modulePixels; x++) {
              pixels[y * imageSize + x] = -16777216;
            }
          }
        }
      }

      final source = zxing.RGBLuminanceSource(imageSize, imageSize, pixels);
      final bitmap = zxing.BinaryBitmap(zxing.HybridBinarizer(source));
      final decoded = zxing.QRCodeReader().decode(bitmap).text;
      expect(decoded, RideJoinLink.shareUrl(code));
      expect(
        RideJoinLink.codeFromScannedValue(decoded),
        RideJoinLink.normalizeRideCode(code),
      );
    }
  });

  test('scanner rejects punctuation and ambiguous link credentials', () {
    for (final value in [
      'ABCD/1234',
      'ABCD\n1234',
      'ABCD_1234',
      'https://rider@ridegether.netlify.app/?ride=ABCD1234',
      'https://ridegether.netlify.app:8443/?ride=ABCD1234',
      'https://ridegether.netlify.app/?ride=ABCD1234&ride=WXYZ5678',
    ]) {
      expect(RideJoinLink.codeFromScannedValue(value), isNull, reason: value);
    }
  });
}
