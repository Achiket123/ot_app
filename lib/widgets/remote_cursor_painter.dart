import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:ot_app/utils/remote_cursor.dart';

class RemoteCursorsPainter extends CustomPainter {
  final Map<int, RemoteCursor> cursors;
  final int documentLength;
  final RenderEditor? Function() findRenderEditor;
  final GlobalKey overlayKey;

  RemoteCursorsPainter({
    required this.cursors,
    required this.documentLength,
    required this.findRenderEditor,
    required this.overlayKey,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (cursors.isEmpty) return;

    final renderEditor = findRenderEditor();
    final overlayBox =
        overlayKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderEditor == null ||
        overlayBox == null ||
        !renderEditor.attached ||
        !renderEditor.hasSize ||
        !overlayBox.attached) {
      return;
    }

    final maxOffset = max(0, documentLength - 1);

    for (final cursor in cursors.values) {
      try {
        final safeOffset = cursor.offset.clamp(0, maxOffset);

        final caretRect = renderEditor.getLocalRectForCaret(
          TextPosition(offset: safeOffset),
        );

        // Convert both corners into overlay coordinates.
        final globalTopLeft = renderEditor.localToGlobal(
          caretRect.topLeft,
          ancestor: overlayBox,
        );

        final globalBottomRight = renderEditor.localToGlobal(
          caretRect.bottomRight,
          ancestor: overlayBox,
        );

        final localCaret = Rect.fromPoints(globalTopLeft, globalBottomRight);

        // Draw cursor.
        final caretPaint = Paint()
          ..color = cursor.color
          ..strokeWidth = 2.0;

        canvas.drawLine(localCaret.topLeft, localCaret.bottomLeft, caretPaint);

        // Create label.
        final textPainter = TextPainter(
          text: TextSpan(
            text: cursor.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();

        const hPad = 8.0;
        const vPad = 3.0;
        const labelGap = 5.0;

        final pillWidth = textPainter.width + hPad * 2;
        final pillHeight = textPainter.height + vPad * 2;

        // Calculate available positions.
        final aboveTop = localCaret.top - pillHeight - labelGap;
        final belowTop = localCaret.bottom + labelGap;

        // Prefer above, otherwise place below.
        final labelTop = aboveTop >= 0 ? aboveTop : belowTop;

        final labelLeft = localCaret.left.clamp(
          0.0,
          max(0.0, size.width - pillWidth),
        );

        final pillRect = Rect.fromLTWH(
          labelLeft.toDouble(),
          labelTop,
          pillWidth,
          pillHeight,
        );

        canvas.drawRRect(
          RRect.fromRectAndRadius(pillRect, const Radius.circular(4)),
          Paint()..color = cursor.color,
        );

        textPainter.paint(
          canvas,
          Offset(pillRect.left + hPad, pillRect.top + vPad),
        );
      } catch (_) {
        // Ignore transient layout mismatches during concurrent edits.
      }
    }
  }

  @override
  bool shouldRepaint(covariant RemoteCursorsPainter oldDelegate) {
    return oldDelegate.documentLength != documentLength ||
        oldDelegate.cursors != cursors;
  }
}

class CursorRepaintNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}
