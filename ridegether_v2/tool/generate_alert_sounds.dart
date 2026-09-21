// Deterministic PCM WAV generator for the two ride-alert sound assets. No speech, no copyrighted
// music, no harsh continuous tone. Run from the `ridegether_v2` project root:
//   dart run tool/generate_alert_sounds.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

const _sampleRate = 44100;

// Bell-like arpeggio notes for the one-shot message chime.
const _c6 = 1046.50;
const _e6 = 1318.51;
const _g6 = 1567.98;

// Alternating urgent pulse notes for the SOS alarm.
const _a5 = 880.00;

void main() {
  final messageFile = File(
    'android/app/src/main/res/raw/ride_message_chime.wav',
  );
  final sosFile = File('android/app/src/main/res/raw/ride_sos_alarm.wav');
  messageFile.parent.createSync(recursive: true);
  messageFile.writeAsBytesSync(_buildWav(_messageSamples()));
  sosFile.writeAsBytesSync(_buildWav(_sosSamples()));
  _verify(messageFile, expectedSeconds: 0.55, toleranceSeconds: 0.01);
  _verify(sosFile, expectedSeconds: 2.5, toleranceSeconds: 0.01);
  stdout.writeln('Generated ${messageFile.path} and ${sosFile.path}.');
}

/// 550 ms ascending C6/E6/G6 bell envelope at low amplitude.
List<double> _messageSamples() {
  const segment = 0.550 / 3;
  return [
    ..._tone(_c6, segment, 0.22, fadeIn: 0.01, fadeOut: 0.05),
    ..._tone(_e6, segment, 0.22, fadeIn: 0.01, fadeOut: 0.05),
    ..._tone(_g6, segment, 0.22, fadeIn: 0.01, fadeOut: 0.08),
  ];
}

/// 1.8 s alternating A5/E6 pulses followed by a 700 ms pause so a plain looping player
/// reproduces "repeat with a pause between loops" without extra native scheduling.
List<double> _sosSamples() {
  final samples = <double>[];
  for (var i = 0; i < 6; i++) {
    final freq = i.isEven ? _a5 : _e6;
    samples.addAll(_tone(freq, 0.2, 0.65, fadeIn: 0.01, fadeOut: 0.02));
    samples.addAll(_silence(0.1));
  }
  samples.addAll(_silence(0.7));
  return samples;
}

List<double> _silence(double seconds) =>
    List<double>.filled((_sampleRate * seconds).round(), 0);

List<double> _tone(
  double freqHz,
  double seconds,
  double amplitude, {
  required double fadeIn,
  required double fadeOut,
}) {
  final total = (_sampleRate * seconds).round();
  final fadeInSamples = (_sampleRate * fadeIn).round();
  final fadeOutSamples = (_sampleRate * fadeOut).round();
  return List<double>.generate(total, (i) {
    final t = i / _sampleRate;
    var envelope = 1.0;
    if (i < fadeInSamples) envelope = i / fadeInSamples;
    if (i >= total - fadeOutSamples) {
      envelope = math.min(envelope, (total - i) / fadeOutSamples);
    }
    return amplitude * envelope * math.sin(2 * math.pi * freqHz * t);
  });
}

Uint8List _buildWav(List<double> samples) {
  final pcm = Int16List(samples.length);
  for (var i = 0; i < samples.length; i++) {
    pcm[i] = (samples[i].clamp(-1.0, 1.0) * 32767).round();
  }
  final dataBytes = pcm.buffer.asUint8List();
  const bitsPerSample = 16;
  const numChannels = 1;
  final byteRate = _sampleRate * numChannels * bitsPerSample ~/ 8;
  final blockAlign = numChannels * bitsPerSample ~/ 8;
  final bytes = BytesBuilder()
    ..add(_ascii('RIFF'))
    ..add(_uint32(36 + dataBytes.length))
    ..add(_ascii('WAVE'))
    ..add(_ascii('fmt '))
    ..add(_uint32(16))
    ..add(_uint16(1))
    ..add(_uint16(numChannels))
    ..add(_uint32(_sampleRate))
    ..add(_uint32(byteRate))
    ..add(_uint16(blockAlign))
    ..add(_uint16(bitsPerSample))
    ..add(_ascii('data'))
    ..add(_uint32(dataBytes.length))
    ..add(dataBytes);
  return bytes.toBytes();
}

List<int> _ascii(String value) => value.codeUnits;

Uint8List _uint32(int value) {
  final bytes = Uint8List(4);
  ByteData.view(bytes.buffer).setUint32(0, value, Endian.little);
  return bytes;
}

Uint8List _uint16(int value) {
  final bytes = Uint8List(2);
  ByteData.view(bytes.buffer).setUint16(0, value, Endian.little);
  return bytes;
}

void _verify(
  File file, {
  required double expectedSeconds,
  required double toleranceSeconds,
}) {
  final bytes = file.readAsBytesSync();
  final view = ByteData.sublistView(bytes);
  final riff = String.fromCharCodes(bytes.sublist(0, 4));
  final wave = String.fromCharCodes(bytes.sublist(8, 12));
  if (riff != 'RIFF' || wave != 'WAVE') {
    throw StateError('${file.path} is not a valid WAV file.');
  }
  final sampleRate = view.getUint32(24, Endian.little);
  final byteRate = view.getUint32(28, Endian.little);
  final dataSize = view.getUint32(40, Endian.little);
  final seconds = dataSize / byteRate;
  if ((seconds - expectedSeconds).abs() > toleranceSeconds) {
    throw StateError(
      '${file.path} duration ${seconds}s does not match expected ${expectedSeconds}s.',
    );
  }
  stdout.writeln(
    '${file.path}: ${sampleRate}Hz, ${seconds.toStringAsFixed(3)}s — OK',
  );
}
