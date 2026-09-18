import 'package:flutter/services.dart';

class NavigationCrashDiagnostics {
  static const _channel = MethodChannel(
    'app.ridegether.mobile/navigation_diagnostics',
  );

  static Future<void> recordStage(String stage) async {
    try {
      await _channel.invokeMethod<void>('recordNavigationStage', {
        'stage': stage,
      });
    } catch (_) {
      // Diagnostics must never interrupt navigation.
    }
  }

  static Future<String?> readPreviousExit() async {
    try {
      final values = await _channel.invokeMapMethod<String, Object?>(
        'getPreviousNavigationExit',
      );
      if (values == null) return null;
      final buffer = StringBuffer()
        ..writeln('Previous navigation process exit')
        ..writeln('Reason: ${values['reason']} (${values['reasonCode']})')
        ..writeln('Status: ${values['status']}')
        ..writeln('Last stage: ${values['lastNavigationStage']}');
      final description = values['description'];
      if (description != null && description.toString().isNotEmpty) {
        buffer.writeln('Description: $description');
      }
      final uncaughtException = values['uncaughtException'];
      if (uncaughtException != null &&
          uncaughtException.toString().trim().isNotEmpty) {
        buffer
          ..writeln('Java exception:')
          ..writeln(uncaughtException.toString().trim());
      }
      final trace = values['trace'];
      if (trace != null && trace.toString().trim().isNotEmpty) {
        buffer
          ..writeln('Android trace:')
          ..write(trace.toString().trim());
      }
      return buffer.toString().trim();
    } catch (_) {
      return null;
    }
  }
}
