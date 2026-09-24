import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('iOS build contract', () {
    test('declares required location and avatar permission descriptions', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();

      expect(plist, contains('<key>NSLocationWhenInUseUsageDescription</key>'));
      expect(
        plist,
        contains('<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>'),
      );
      expect(plist, contains('<key>NSCameraUsageDescription</key>'));
      expect(plist, contains('<key>NSPhotoLibraryUsageDescription</key>'));
      expect(plist, contains('<string>location</string>'));
    });

    test('uses the RideGether product name', () {
      final plist = File('ios/Runner/Info.plist').readAsStringSync();

      expect(
        plist,
        matches(
          RegExp(
            r'<key>CFBundleDisplayName</key>\s*<string>RideGether</string>',
          ),
        ),
      );
    });

    test('keeps the Google iOS key outside tracked configuration', () {
      final debugConfig = File(
        'ios/Flutter/Debug.xcconfig',
      ).readAsStringSync();
      final releaseConfig = File(
        'ios/Flutter/Release.xcconfig',
      ).readAsStringSync();
      final example = File(
        'ios/Flutter/Secrets.xcconfig.example',
      ).readAsStringSync();

      expect(debugConfig, contains('#include? "Secrets.xcconfig"'));
      expect(releaseConfig, contains('#include? "Secrets.xcconfig"'));
      expect(example, matches(RegExp(r'GOOGLE_MAPS_API_KEY\s*=')));
      expect(example, isNot(contains('AIza')));
    });
  });
}
