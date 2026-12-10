import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../domain/ride_join_link.dart';

class RideQrScannerScreen extends StatefulWidget {
  const RideQrScannerScreen({super.key});

  @override
  State<RideQrScannerScreen> createState() => _RideQrScannerScreenState();
}

class _RideQrScannerScreenState extends State<RideQrScannerScreen> {
  bool _completed = false;
  String? _message;

  void _onDetect(BarcodeCapture capture) {
    if (_completed) return;
    final value = capture.barcodes.firstOrNull?.rawValue;
    final code = RideJoinLink.codeFromScannedValue(value);
    if (code != null) {
      _completed = true;
      Navigator.of(context).pop(code);
      return;
    }
    if (value != null && _message == null) {
      setState(
        () => _message = 'This QR code is not a valid RideGether invite.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan ride QR')),
    body: Stack(
      fit: StackFit.expand,
      children: [
        MobileScanner(onDetect: _onDetect),
        IgnorePointer(
          child: Center(
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 3),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
        if (_message case final message?)
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: Material(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(message, textAlign: TextAlign.center),
              ),
            ),
          ),
      ],
    ),
  );
}
