import 'package:flutter/material.dart';
import '../theme.dart';

/// Dynamic Anatomical Face & Multi-Zone ROI Overlay Painter.
///
/// Responsibilities:
/// 1. Renders facial boundary oval dynamically tracking the detected face box.
/// 2. Projects strictly aligned FOREHEAD, L-CHEEK, and R-CHEEK ROIs based on face proportions.
/// 3. Visually distinguishes between LOCKED (face detected & stable) vs SEARCHING (no face detected).
/// 4. Provides clean, non-overlapping floating badge labels for all three physiological zones.
/// 5. Applies privacy masks (ROI-only isolation or background blur surround).
class FaceOverlayPainter extends CustomPainter {
  final bool isFaceDetected;
  final bool isAligned;
  final String privacyMode; // 'background_blur', 'roi_only', 'full_frame'
  final Rect? faceBoxNorm; // Normalized [0, 1] face bounding box
  final Rect? foreheadRoiNorm;
  final Rect? leftCheekRoiNorm;
  final Rect? rightCheekRoiNorm;
  final String? statusMessage;

  FaceOverlayPainter({
    this.isFaceDetected = false,
    this.isAligned = false,
    this.privacyMode = 'background_blur',
    this.faceBoxNorm,
    this.foreheadRoiNorm,
    this.leftCheekRoiNorm,
    this.rightCheekRoiNorm,
    this.statusMessage,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final Rect faceRect;
    final Rect fhRect;
    final Rect lcRect;
    final Rect rcRect;

    if (isFaceDetected && faceBoxNorm != null && foreheadRoiNorm != null && leftCheekRoiNorm != null && rightCheekRoiNorm != null) {
      // Map normalized [0, 1] detected face coordinates to screen viewport pixels
      faceRect = Rect.fromLTRB(
        faceBoxNorm!.left * size.width,
        faceBoxNorm!.top * size.height,
        faceBoxNorm!.right * size.width,
        faceBoxNorm!.bottom * size.height,
      );
      fhRect = Rect.fromLTRB(
        foreheadRoiNorm!.left * size.width,
        foreheadRoiNorm!.top * size.height,
        foreheadRoiNorm!.right * size.width,
        foreheadRoiNorm!.bottom * size.height,
      );
      lcRect = Rect.fromLTRB(
        leftCheekRoiNorm!.left * size.width,
        leftCheekRoiNorm!.top * size.height,
        leftCheekRoiNorm!.right * size.width,
        leftCheekRoiNorm!.bottom * size.height,
      );
      rcRect = Rect.fromLTRB(
        rightCheekRoiNorm!.left * size.width,
        rightCheekRoiNorm!.top * size.height,
        rightCheekRoiNorm!.right * size.width,
        rightCheekRoiNorm!.bottom * size.height,
      );
    } else {
      // Searching reference guide (centered proportional oval)
      final center = Offset(size.width / 2, size.height * 0.48);
      final ovalWidth = size.width * 0.62;
      final ovalHeight = size.height * 0.52;

      faceRect = Rect.fromCenter(
        center: center,
        width: ovalWidth,
        height: ovalHeight,
      );
      fhRect = Rect.fromCenter(
        center: Offset(center.dx, center.dy - ovalHeight * 0.28),
        width: ovalWidth * 0.44,
        height: ovalHeight * 0.16,
      );
      lcRect = Rect.fromCenter(
        center: Offset(center.dx - ovalWidth * 0.26, center.dy + ovalHeight * 0.06),
        width: ovalWidth * 0.24,
        height: ovalHeight * 0.16,
      );
      rcRect = Rect.fromCenter(
        center: Offset(center.dx + ovalWidth * 0.26, center.dy + ovalHeight * 0.06),
        width: ovalWidth * 0.24,
        height: ovalHeight * 0.16,
      );
    }

    final fullScreenPath = Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height));

    // Privacy Masking
    if (privacyMode == 'roi_only') {
      final roiUnionPath = Path()
        ..addRect(fhRect)
        ..addRect(lcRect)
        ..addRect(rcRect);
      final maskedSurround = Path.combine(PathOperation.difference, fullScreenPath, roiUnionPath);
      final blackoutPaint = Paint()..color = const Color(0xF20B192C);
      canvas.drawPath(maskedSurround, blackoutPaint);
    } else if (privacyMode == 'background_blur') {
      final ovalPath = Path()..addOval(faceRect);
      final backgroundMask = Path.combine(PathOperation.difference, fullScreenPath, ovalPath);
      final vignettePaint = Paint()..color = const Color(0xCC0B192C);
      canvas.drawPath(backgroundMask, vignettePaint);
    } else {
      final ovalPath = Path()..addOval(faceRect);
      final backgroundMask = Path.combine(PathOperation.difference, fullScreenPath, ovalPath);
      final vignettePaint = Paint()..color = Colors.black.withOpacity(0.35);
      canvas.drawPath(backgroundMask, vignettePaint);
    }

    // Color theme based on detection and lock state:
    // - Green: Face detected and actively acquiring / scanning
    // - Teal: Face detected and locked in preview
    // - Amber: Searching for face (unlocked / no face in frame)
    final Color activeColor;
    if (!isFaceDetected) {
      activeColor = BiomedicalTheme.accentAmber;
    } else if (isAligned) {
      activeColor = BiomedicalTheme.accentGreen;
    } else {
      activeColor = BiomedicalTheme.accentTeal;
    }

    // Face Outer Oval Guide
    final ovalBorderPaint = Paint()
      ..color = activeColor.withOpacity(isFaceDetected ? 0.90 : 0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = isFaceDetected ? 2.6 : 1.8;
    canvas.drawOval(faceRect, ovalBorderPaint);

    // Dynamic Corner Accents around Face Oval
    _drawCornerAccents(canvas, faceRect, activeColor);

    // Anatomical ROI Boxes (Forehead, Left Cheek, Right Cheek)
    final roiStrokePaint = Paint()
      ..color = activeColor.withOpacity(isFaceDetected ? 0.95 : 0.45)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;

    canvas.drawRRect(RRect.fromRectAndRadius(fhRect, const Radius.circular(4)), roiStrokePaint);
    canvas.drawRRect(RRect.fromRectAndRadius(lcRect, const Radius.circular(4)), roiStrokePaint);
    canvas.drawRRect(RRect.fromRectAndRadius(rcRect, const Radius.circular(4)), roiStrokePaint);

    // If face is detected, fill ROIs with subtle translucent tint
    if (isFaceDetected) {
      final roiFillPaint = Paint()
        ..color = activeColor.withOpacity(0.08)
        ..style = PaintingStyle.fill;
      canvas.drawRect(fhRect, roiFillPaint);
      canvas.drawRect(lcRect, roiFillPaint);
      canvas.drawRect(rcRect, roiFillPaint);
    }

    // Clean Floating Pill Labels (Carefully positioned to avoid eyes, nose, and lips)
    _drawBadgeLabel(
      canvas,
      'FOREHEAD ROI',
      Offset(fhRect.center.dx, fhRect.top - 12),
      activeColor,
    );
    _drawBadgeLabel(
      canvas,
      'L-CHEEK',
      Offset(lcRect.center.dx, lcRect.bottom + 12),
      activeColor,
    );
    _drawBadgeLabel(
      canvas,
      'R-CHEEK',
      Offset(rcRect.center.dx, rcRect.bottom + 12),
      activeColor,
    );

    // Searching guidance overlay in center of frame when no face is present
    if (!isFaceDetected) {
      _drawSearchingNotice(canvas, faceRect);
    }
  }

  void _drawCornerAccents(Canvas canvas, Rect rect, Color color) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;

    const double armLength = 16.0;

    // Top-left
    canvas.drawLine(Offset(rect.left, rect.top + armLength), Offset(rect.left, rect.top), paint);
    canvas.drawLine(Offset(rect.left, rect.top), Offset(rect.left + armLength, rect.top), paint);

    // Top-right
    canvas.drawLine(Offset(rect.right - armLength, rect.top), Offset(rect.right, rect.top), paint);
    canvas.drawLine(Offset(rect.right, rect.top), Offset(rect.right, rect.top + armLength), paint);

    // Bottom-left
    canvas.drawLine(Offset(rect.left, rect.bottom - armLength), Offset(rect.left, rect.bottom), paint);
    canvas.drawLine(Offset(rect.left, rect.bottom), Offset(rect.left + armLength, rect.bottom), paint);

    // Bottom-right
    canvas.drawLine(Offset(rect.right - armLength, rect.bottom), Offset(rect.right, rect.bottom), paint);
    canvas.drawLine(Offset(rect.right, rect.bottom), Offset(rect.right, rect.bottom - armLength), paint);
  }

  void _drawBadgeLabel(Canvas canvas, String text, Offset centerOffset, Color color) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 9.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    final pillWidth = tp.width + 10;
    final pillHeight = tp.height + 6;
    final pillRect = Rect.fromCenter(
      center: centerOffset,
      width: pillWidth,
      height: pillHeight,
    );

    // Background pill container
    final pillBgPaint = Paint()
      ..color = Colors.black.withOpacity(0.75)
      ..style = PaintingStyle.fill;
    final pillBorderPaint = Paint()
      ..color = color.withOpacity(0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    canvas.drawRRect(RRect.fromRectAndRadius(pillRect, const Radius.circular(5)), pillBgPaint);
    canvas.drawRRect(RRect.fromRectAndRadius(pillRect, const Radius.circular(5)), pillBorderPaint);

    tp.paint(canvas, Offset(pillRect.left + 5, pillRect.top + 3));
  }

  void _drawSearchingNotice(Canvas canvas, Rect faceRect) {
    final tp = TextPainter(
      text: const TextSpan(
        text: 'ALIGN FACE IN FRAME\nKeep steady inside oval',
        style: TextStyle(
          color: BiomedicalTheme.accentAmber,
          fontSize: 12,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.6,
          height: 1.4,
        ),
      ),
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout();

    final pillRect = Rect.fromCenter(
      center: faceRect.center,
      width: tp.width + 24,
      height: tp.height + 16,
    );

    final bgPaint = Paint()
      ..color = Colors.black.withOpacity(0.85)
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = BiomedicalTheme.accentAmber.withOpacity(0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    canvas.drawRRect(RRect.fromRectAndRadius(pillRect, const Radius.circular(8)), bgPaint);
    canvas.drawRRect(RRect.fromRectAndRadius(pillRect, const Radius.circular(8)), borderPaint);

    tp.paint(canvas, Offset(pillRect.left + 12, pillRect.top + 8));
  }

  @override
  bool shouldRepaint(covariant FaceOverlayPainter oldDelegate) {
    return oldDelegate.isFaceDetected != isFaceDetected ||
        oldDelegate.isAligned != isAligned ||
        oldDelegate.privacyMode != privacyMode ||
        oldDelegate.faceBoxNorm != faceBoxNorm ||
        oldDelegate.foreheadRoiNorm != foreheadRoiNorm ||
        oldDelegate.leftCheekRoiNorm != leftCheekRoiNorm ||
        oldDelegate.rightCheekRoiNorm != rightCheekRoiNorm ||
        oldDelegate.statusMessage != statusMessage;
  }
}

