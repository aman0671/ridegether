import 'package:qr/qr.dart' as qr;

final class RideJoinLink {
  static const host = 'ridegether.netlify.app';

  static String? normalizeRideCode(String value) {
    final input = value.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9]{4}-?[A-Z0-9]{4}$').hasMatch(input)) return null;
    final code = input.replaceAll('-', '');
    return '${code.substring(0, 4)}-${code.substring(4)}';
  }

  static String? codeFromUri(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host.toLowerCase() != host ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        (uri.queryParametersAll['ride']?.length ?? 0) > 1) {
      return null;
    }
    final queryCode = uri.queryParameters['ride'];
    final pathCode =
        uri.pathSegments.length == 2 && uri.pathSegments.first == 'ride'
        ? uri.pathSegments.last
        : null;
    final rawCode = queryCode ?? pathCode;
    if (rawCode == null) return null;
    return normalizeRideCode(rawCode);
  }

  static String? codeFromScannedValue(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.hasScheme) return codeFromUri(uri);
    return normalizeRideCode(trimmed);
  }

  static String shareUrl(String code) {
    final normalized = normalizeRideCode(code);
    if (normalized == null) throw const FormatException('Invalid ride code');
    return Uri.https(host, '/', {'ride': normalized}).toString();
  }

  static List<List<bool>> qrModules(String code) {
    final image = qr.QrImage(
      qr.QrCode.fromData(
        data: shareUrl(code),
        errorCorrectLevel: qr.QrErrorCorrectLevel.M,
      ),
    );
    return List<List<bool>>.generate(
      image.moduleCount,
      (row) => List<bool>.generate(
        image.moduleCount,
        (column) => image.isDark(row, column),
        growable: false,
      ),
      growable: false,
    );
  }
}
