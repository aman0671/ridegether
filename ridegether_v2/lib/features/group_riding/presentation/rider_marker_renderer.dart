import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:characters/characters.dart' as characters;
import 'package:flutter/material.dart';

import '../domain/rider_marker_state.dart';

String riderInitials(String displayName) {
  final parts = displayName
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length > 1) {
    return '${characters.Characters(parts.first).first}${characters.Characters(parts.last).first}'
        .toUpperCase();
  }
  return characters.Characters(parts.single).take(2).join().toUpperCase();
}

/// Renders an avatar entirely on-device so remote avatar failures do not block map markers.
class RiderMarkerRenderer {
  static const _size = 96.0;
  static const _labelHeight = 26.0;
  static const _palette = <Color>[
    Color(0xff0b57d0),
    Color(0xff9c27b0),
    Color(0xff00796b),
    Color(0xffef6c00),
  ];

  Future<ByteData> render(
    RiderMarkerState state,
    Uint8List? avatarBytes,
  ) async {
    ui.Image? avatar;
    if (avatarBytes != null) {
      try {
        final codec = await ui.instantiateImageCodec(avatarBytes);
        try {
          avatar = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } on Object {
        avatar = null;
      }
    }
    try {
      return await _render(state, avatar);
    } finally {
      avatar?.dispose();
    }
  }

  Future<ByteData> _render(RiderMarkerState state, ui.Image? avatar) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final center = const Offset(_size / 2, _size / 2);
    final circle = Rect.fromCircle(center: center, radius: _size / 2 - 4);
    final color = _palette[_stableHash(state.memberId) % _palette.length];
    canvas.drawCircle(center, _size / 2, Paint()..color = Colors.white);
    canvas.save();
    canvas.clipPath(Path()..addOval(circle));
    if (avatar != null) {
      canvas.drawImageRect(
        avatar,
        Rect.fromLTWH(0, 0, avatar.width.toDouble(), avatar.height.toDouble()),
        circle,
        Paint()..filterQuality = FilterQuality.high,
      );
    } else {
      canvas.drawCircle(center, circle.width / 2, Paint()..color = color);
      _paintCenteredText(
        canvas,
        riderInitials(state.displayName),
        center,
        30,
        Colors.white,
        FontWeight.w700,
      );
    }
    canvas.restore();
    canvas.drawCircle(
      center,
      circle.width / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = state.isSos ? 6 : 3.5
        ..color = state.isSos
            ? const Color(0xffd93025)
            : _freshnessColor(state.freshness),
    );
    if (state.isSos) {
      const badgeCenter = Offset(_size - 14, 14);
      canvas.drawCircle(
        badgeCenter,
        13,
        Paint()..color = const Color(0xffd93025),
      );
      _paintCenteredText(
        canvas,
        '!',
        badgeCenter,
        17,
        Colors.white,
        FontWeight.w800,
      );
    }
    _paintCenteredText(
      canvas,
      state.displayName.trim().split(RegExp(r'\s+')).firstOrNull ?? '',
      Offset(center.dx, _size + 12),
      14,
      Colors.black87,
      FontWeight.w600,
    );
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(
        _size.toInt(),
        (_size + _labelHeight).toInt(),
      );
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) {
          throw StateError('Could not encode rider marker PNG.');
        }
        return bytes;
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  void _paintCenteredText(
    Canvas canvas,
    String text,
    Offset center,
    double size,
    Color color,
    FontWeight weight,
  ) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: color, fontSize: size, fontWeight: weight),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    );
    try {
      painter.layout(maxWidth: _size - 8);
      painter.paint(
        canvas,
        Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
      );
    } finally {
      painter.dispose();
    }
  }

  Color _freshnessColor(RiderFreshness freshness) => switch (freshness) {
    RiderFreshness.live => const Color(0xff2e7d32),
    RiderFreshness.delayed => const Color(0xffffa000),
    RiderFreshness.stale => const Color(0xff757575),
  };

  int _stableHash(String value) {
    var hash = 0;
    for (final codeUnit in value.codeUnits) {
      hash = ((hash * 31) + codeUnit) & 0x7fffffff;
    }
    return hash;
  }
}

extension on List<String> {
  String? get firstOrNull => isEmpty ? null : first;
}
