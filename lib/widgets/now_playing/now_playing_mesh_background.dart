import 'dart:math' as math;
import 'package:flutter/material.dart';

/// High-performance multi-point ambient mesh gradient background.
///
/// Renders soft overlapping radial gradients directly via a single [CustomPaint]
/// wrapped in [RepaintBoundary] — completely eliminating the per-frame
/// full-screen `ImageFilter.blur(sigma: 42)` pass that bottlenecked Mali-G52/G57
/// GPUs on MediaTek Helio G devices, while forwarding [child] through
/// [AnimatedBuilder.child] so the Now Playing UI is never rebuilt on animation ticks.
class NowPlayingMeshBackground extends StatelessWidget {
  final Color targetTopColor;
  final Color targetMidColor;
  final Color targetAccentColor;
  final Animation<double> animation;
  final bool isDark;
  final bool animate;
  final Widget child;

  const NowPlayingMeshBackground({
    super.key,
    required this.targetTopColor,
    required this.targetMidColor,
    required this.targetAccentColor,
    required this.animation,
    required this.isDark,
    this.animate = true,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOut,
      tween: ColorTween(end: targetTopColor),
      child: child,
      builder: (context, topColor, staticChild) {
        return TweenAnimationBuilder<Color?>(
          duration: const Duration(milliseconds: 520),
          curve: Curves.easeOut,
          tween: ColorTween(end: targetMidColor),
          child: staticChild,
          builder: (context, midColor, staticChild2) {
            return TweenAnimationBuilder<Color?>(
              duration: const Duration(milliseconds: 520),
              curve: Curves.easeOut,
              tween: ColorTween(end: targetAccentColor),
              child: staticChild2,
              builder: (context, accentColor, staticChild3) {
                final c1 = topColor ?? targetTopColor;
                final c2 = midColor ?? targetMidColor;
                final c3 = accentColor ?? targetAccentColor;

                final Widget meshCanvas = animate
                    ? AnimatedBuilder(
                        animation: animation,
                        builder: (context, _) {
                          // Quantize subtly to ~30 steps/sec equivalent smoothness
                          // without redundant micro-repaints.
                          return CustomPaint(
                            painter: _MeshBlobPainter(
                              c1: c1,
                              c2: c2,
                              c3: c3,
                              t: animation.value,
                              isDark: isDark,
                            ),
                            child: const SizedBox.expand(),
                          );
                        },
                      )
                    : CustomPaint(
                        painter: _MeshBlobPainter(
                          c1: c1,
                          c2: c2,
                          c3: c3,
                          t: 0.12,
                          isDark: isDark,
                        ),
                        child: const SizedBox.expand(),
                      );

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(child: meshCanvas),
                    staticChild3!,
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

class _MeshBlobPainter extends CustomPainter {
  final Color c1;
  final Color c2;
  final Color c3;
  final double t;
  final bool isDark;

  const _MeshBlobPainter({
    required this.c1,
    required this.c2,
    required this.c3,
    required this.t,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final isLandscape = size.width > size.height;

    // 1. Base linear gradient
    final basePaint = Paint()
      ..shader = LinearGradient(
        begin: isLandscape ? Alignment.centerLeft : Alignment.topCenter,
        end: isLandscape ? Alignment.centerRight : Alignment.bottomCenter,
        colors: [c1, c3],
      ).createShader(rect);
    canvas.drawRect(rect, basePaint);

    // 2. Soft overlapping radial gradient blobs (visually smooth without any Gaussian blur pass)
    final baseRadius = (isLandscape ? size.height : size.width) * 0.88;
    final angle = t * math.pi * 2;
    final double x1, y1, x2, y2, x3, y3, x4, y4;

    if (isLandscape) {
      x1 = 0.12 + 0.32 * ((math.sin(angle) + 1) * 0.5);
      y1 = 0.20 + 0.60 * ((math.cos(angle) + 1) * 0.5);

      x2 = 0.56 + 0.34 * ((math.cos(angle + math.pi) + 1) * 0.5);
      y2 = 0.20 + 0.60 * ((math.sin(angle * 2) + 1) * 0.5);

      x3 = 0.28 + 0.44 * ((math.sin(angle * 2 + math.pi / 4) + 1) * 0.5);
      y3 = 0.15 + 0.70 * ((math.cos(angle + math.pi / 4) + 1) * 0.5);

      x4 = 0.15 + 0.70 * ((math.cos(angle + math.pi / 2) + 1) * 0.5);
      y4 = 0.25 + 0.50 * ((math.sin(angle + math.pi / 2) + 1) * 0.5);
    } else {
      x1 = 0.20 + 0.60 * ((math.sin(angle) + 1) * 0.5);
      y1 = 0.12 + 0.34 * ((math.cos(angle) + 1) * 0.5);

      x2 = 0.20 + 0.60 * ((math.cos(angle + math.pi) + 1) * 0.5);
      y2 = 0.55 + 0.35 * ((math.sin(angle * 2) + 1) * 0.5);

      x3 = 0.10 + 0.55 * ((math.sin(angle * 2 + math.pi / 4) + 1) * 0.5);
      y3 = 0.30 + 0.42 * ((math.cos(angle + math.pi / 4) + 1) * 0.5);

      x4 = 0.35 + 0.55 * ((math.cos(angle + math.pi / 2) + 1) * 0.5);
      y4 = 0.25 + 0.45 * ((math.sin(angle + math.pi / 2) + 1) * 0.5);
    }

    void drawBlob(double nx, double ny, Color color, double scale) {
      final center = Offset(nx * size.width, ny * size.height);
      final radius = baseRadius * scale;
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: 0.72),
            color.withValues(alpha: 0.38),
            color.withValues(alpha: 0.12),
            color.withValues(alpha: 0.0),
          ],
          stops: const [0.0, 0.38, 0.72, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    drawBlob(x1, y1, c1, 1.15);
    drawBlob(x2, y2, c2, 1.22);
    drawBlob(x3, y3, c3, 1.08);
    drawBlob(x4, y4, c2, 1.25);

    // 3. Subtle radial vignette for depth & text contrast
    final vignettePaint = Paint()
      ..shader = RadialGradient(
        center: Alignment.topCenter,
        radius: 1.1,
        colors: [
          Colors.transparent,
          (isDark ? Colors.black : Colors.white)
              .withValues(alpha: isDark ? 0.24 : 0.16),
        ],
        stops: const [0.55, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, vignettePaint);
  }

  @override
  bool shouldRepaint(covariant _MeshBlobPainter old) =>
      // 14s ambient cycle quantized to ~30fps: visually identical smooth drift
      // while cutting full-screen GPU fragment shader fill-rate by 50-75%.
      (old.t * 420).round() != (t * 420).round() ||
      old.c1 != c1 ||
      old.c2 != c2 ||
      old.c3 != c3 ||
      old.isDark != isDark;
}
